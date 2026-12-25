// Edge Function « send-mobile-notification » (Deno, Supabase Edge Runtime).
//
// Appelée par un Database Webhook Supabase après chaque INSERT dans
// public.user_notifications. Envoie une alerte push générique aux
// installations actives du destinataire via l'API Expo Push. Le centre de
// notifications reste la source de vérité : le push ne porte que
// l'identifiant de la notification interne et une version de format.
//
// Variables d'environnement (jamais dans Git) :
// - SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY : fournies par Supabase ;
// - PUSH_WEBHOOK_SECRET : secret partagé avec le webhook (en-tête
//   `x-spotride-webhook-secret`) ;
// - EXPO_ACCESS_TOKEN (facultatif) : si la sécurité renforcée des push est
//   activée sur le compte Expo.
//
// Aucun jeton, secret ni contenu de notification n'est journalisé.

import { createClient } from 'npm:@supabase/supabase-js@2';

const EXPO_PUSH_URL = 'https://exp.host/--/api/v2/push/send';
/** Taille maximale d'un lot accepté par l'API Expo Push. */
const BATCH_SIZE = 100;
const EXPO_TIMEOUT_MS = 10_000;
const PAYLOAD_VERSION = 1;

/** Contenu visible (écran verrouillé compris) : toujours générique. */
const PUSH_TITLE = 'Nouvelle activité sur Spotride';
const PUSH_BODY = 'Une mise à jour concernant ta contribution est disponible.';
const ANDROID_CHANNEL_ID = 'proposal-updates';

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

type Target = { installation: string; expo_push_token: string };
type Outcome = {
  installation: string;
  status: 'sent' | 'invalid' | 'failed' | 'retry';
  ticket_id?: string;
  error_code?: string;
};

const json = (status: number, body: Record<string, unknown>) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { 'content-type': 'application/json; charset=utf-8' },
  });

/** Comparaison à temps constant (le secret n'est jamais renvoyé ni journalisé). */
function safeEqual(a: string, b: string): boolean {
  const left = new TextEncoder().encode(a);
  const right = new TextEncoder().encode(b);
  let diff = left.length ^ right.length;
  const length = Math.max(left.length, right.length);
  for (let index = 0; index < length; index += 1) {
    diff |= (left[index] ?? 0) ^ (right[index] ?? 0);
  }
  return diff === 0;
}

/** Charge utile du Database Webhook : INSERT sur public.user_notifications. */
function parseWebhook(body: unknown): string | null {
  if (typeof body !== 'object' || body === null) return null;
  const { type, schema, table, record } = body as Record<string, unknown>;
  if (type !== 'INSERT' || schema !== 'public' || table !== 'user_notifications') return null;
  if (typeof record !== 'object' || record === null) return null;
  const { id, user_id } = record as Record<string, unknown>;
  if (typeof id !== 'string' || !UUID.test(id)) return null;
  if (typeof user_id !== 'string' || !UUID.test(user_id)) return null;
  return id;
}

function classifyTicket(target: Target, ticket: unknown): Outcome {
  if (typeof ticket !== 'object' || ticket === null) {
    return { installation: target.installation, status: 'retry' };
  }
  const { status, id, details } = ticket as {
    status?: unknown;
    id?: unknown;
    details?: { error?: unknown };
  };
  if (status === 'ok') {
    return {
      installation: target.installation,
      status: 'sent',
      ticket_id: typeof id === 'string' ? id.slice(0, 200) : undefined,
    };
  }
  const code = typeof details?.error === 'string' ? details.error.slice(0, 80) : 'unknown';
  if (code === 'DeviceNotRegistered') {
    return { installation: target.installation, status: 'invalid', error_code: code };
  }
  if (code === 'MessageRateExceeded') {
    return { installation: target.installation, status: 'retry', error_code: code };
  }
  return { installation: target.installation, status: 'failed', error_code: code };
}

/** Envoi d'un lot ; en cas d'échec global, tout reste en attente (`retry`). */
async function sendBatch(
  notificationId: string,
  batch: Target[],
  accessToken: string | undefined,
): Promise<Outcome[]> {
  const messages = batch.map((target) => ({
    to: target.expo_push_token,
    title: PUSH_TITLE,
    body: PUSH_BODY,
    sound: 'default',
    priority: 'default',
    channelId: ANDROID_CHANNEL_ID,
    // Uniquement l'identifiant interne et la version du format (jamais de route).
    data: { v: PAYLOAD_VERSION, notificationId },
  }));
  const headers: Record<string, string> = {
    'content-type': 'application/json',
    accept: 'application/json',
    'accept-encoding': 'gzip, deflate',
  };
  if (accessToken) headers.authorization = `Bearer ${accessToken}`;
  try {
    const response = await fetch(EXPO_PUSH_URL, {
      method: 'POST',
      headers,
      body: JSON.stringify(messages),
      signal: AbortSignal.timeout(EXPO_TIMEOUT_MS),
    });
    if (!response.ok) return batch.map((t) => ({ installation: t.installation, status: 'retry' }));
    const payload = (await response.json().catch(() => null)) as { data?: unknown } | null;
    const tickets = Array.isArray(payload?.data) ? payload.data : null;
    if (!tickets || tickets.length !== batch.length) {
      return batch.map((t) => ({ installation: t.installation, status: 'retry' }));
    }
    return batch.map((target, index) => classifyTicket(target, tickets[index]));
  } catch {
    return batch.map((t) => ({ installation: t.installation, status: 'retry' }));
  }
}

Deno.serve(async (request) => {
  if (request.method !== 'POST') return json(405, { error: 'method_not_allowed' });

  const secret = Deno.env.get('PUSH_WEBHOOK_SECRET') ?? '';
  const url = Deno.env.get('SUPABASE_URL') ?? '';
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';
  if (secret.length < 32 || !url || !serviceKey) {
    return json(500, { error: 'not_configured' });
  }
  const provided = request.headers.get('x-spotride-webhook-secret') ?? '';
  if (!safeEqual(provided, secret)) return json(401, { error: 'unauthorized' });

  let body: unknown;
  try {
    body = await request.json();
  } catch {
    return json(400, { error: 'invalid_payload' });
  }
  const notificationId = parseWebhook(body);
  if (!notificationId) return json(400, { error: 'invalid_payload' });

  const admin = createClient(url, serviceKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  const { data, error } = await admin.rpc('claim_push_deliveries', {
    p_notification_id: notificationId,
  });
  if (error) return json(503, { error: 'database_unavailable' });

  const targets = (Array.isArray(data) ? data : []).filter(
    (row): row is Target =>
      typeof row?.installation === 'string' && typeof row?.expo_push_token === 'string',
  );
  // Aucun appareil actif (ou livraisons déjà envoyées) : rien à faire.
  if (targets.length === 0) return json(200, { sent: 0, pending: 0 });

  const accessToken = Deno.env.get('EXPO_ACCESS_TOKEN') || undefined;
  const outcomes: Outcome[] = [];
  for (let index = 0; index < targets.length; index += BATCH_SIZE) {
    outcomes.push(...(await sendBatch(notificationId, targets.slice(index, index + BATCH_SIZE), accessToken)));
  }

  const { error: completeError } = await admin.rpc('complete_push_deliveries', {
    p_notification_id: notificationId,
    p_results: outcomes,
  });
  if (completeError) return json(503, { error: 'database_unavailable' });

  const count = (status: Outcome['status']) => outcomes.filter((o) => o.status === status).length;
  return json(200, {
    sent: count('sent'),
    pending: count('retry'),
    failed: count('failed'),
    disabled: count('invalid'),
  });
});
