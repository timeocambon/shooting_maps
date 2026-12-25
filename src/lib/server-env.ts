import "server-only";

import { z } from "zod";

const serverEnvSchema = z.object({
  BREVO_API_KEY: z.string().min(1).optional(),
  BREVO_SENDER_EMAIL: z.email().optional(),
  BREVO_SENDER_NAME: z.string().min(1).max(120).default("Spotride"),
  /** Secret des tâches planifiées (Vercel Cron) ; absent → routes fermées. */
  CRON_SECRET: z.string().min(32).optional(),
  NEXT_PUBLIC_SITE_URL: z.url().default("http://127.0.0.1:3000"),
  SUPABASE_SERVICE_ROLE_KEY: z.string().min(1).optional(),
});

export function getServerEnv() {
  return serverEnvSchema.parse({
    BREVO_API_KEY: process.env.BREVO_API_KEY || undefined,
    BREVO_SENDER_EMAIL: process.env.BREVO_SENDER_EMAIL || undefined,
    BREVO_SENDER_NAME: process.env.BREVO_SENDER_NAME || undefined,
    CRON_SECRET: process.env.CRON_SECRET || undefined,
    NEXT_PUBLIC_SITE_URL: process.env.NEXT_PUBLIC_SITE_URL || undefined,
    SUPABASE_SERVICE_ROLE_KEY: process.env.SUPABASE_SERVICE_ROLE_KEY || undefined,
  });
}

