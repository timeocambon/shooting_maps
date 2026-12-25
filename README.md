# Spotride Toulouse

Application web communautaire pour découvrir et proposer des lieux adaptés aux
shootings photo de motos autour de Toulouse.

Les parcours des lots 1 à 4 sont maintenant reliés de bout en bout. La prochaine
étape est le **lot 5 — qualité, conformité et exploitation** du MVP.

## Documentation

- [Cahier des charges du MVP](docs/cahier-des-charges-mvp.md)
- [Plan de développement du MVP](docs/plan-developpement-mvp.md)
- [Décisions techniques à valider](docs/decisions-techniques.md)
- [Checklist de lancement](docs/checklist-lancement-mvp.md)
- [Développement local](docs/developpement-local.md)

## Périmètre immédiat

Le développement porte d'abord sur les fonctionnalités P0 : découverte des
spots, fiches détaillées, contribution vérifiée par e-mail, signalements et
administration de la modération. L'annuaire de photographes et la monétisation
restent hors du MVP.

## Socle disponible

- carte MapLibre et catalogue public responsive ;
- fiches détaillées avec avertissements prioritaires ;
- mode de démonstration sans service externe ;
- base locale Supabase/PostgreSQL avec PostGIS et migrations reproductibles ;
- coordonnées sensibles arrondies avant de quitter la base ;
- authentification d'administration par mot de passe et TOTP ;
- rôles, politiques d'accès, transitions d'état et journal de modération ;
- formulaire public guidé en cinq étapes avec brouillon local de sept jours ;
- contrôle du contenu réel des photos, originaux privés et variantes WebP sans métadonnées ;
- confirmation d'e-mail par lien temporaire et numéro de suivi ;
- file de modération avec publication, demande de précisions, refus et doublon ;
- publication atomique des fiches et de leur galerie après décision manuelle.
- signalement public avec contact conditionnel, anti-robot et limitation de débit ;
- priorité haute automatique et masquage immédiat lors d’une alerte sensible ;
- file de traitement des signalements avec décision et note interne ;
- catalogue administrable avec recherche, correction, archivage et restauration ;
- relance automatique de vérification des fiches anciennes à l’ouverture de
  l’administration ;
- page publique explicative sans coordonnées pour une fiche masquée ou archivée.
- notifications des contributeurs pour l’application mobile
  (`20261211120000_notifications_utilisateur.sql`, voir ci-dessous).

## Annuaire des photographes (application mobile)

- Migration `20261214100000_annuaire_photographes_mobile.sql` (à appliquer
  plus tard) : trois RPC publiques en lecture, sans changer
  `list_public_photographers` ni le site :
  `list_public_photographers_page` (pagination par curseur nom + id, 30 au
  plus, recherche sur le nom, l’accroche et la zone publiques, filtre de
  zone), `list_public_photographer_locations` (zones renseignées, 30 au plus)
  et `get_public_photographer` (fiche par slug, `is_mine` vrai seulement pour
  le propriétaire connecté).
- Mêmes règles que le site : profils `published` uniquement, photos
  approuvées uniquement. Jamais `contact_email`, `internal_note`,
  `owner_user_id` ni état de modération.
- Tests : `supabase/tests/database/photographers_mobile.test.sql`.

## Profil photographe depuis l’application mobile

- Migration `20261214110000_profil_photographe_mobile.sql` (à appliquer plus
  tard). Le parcours web ne change pas ; l’application lit et modifie la fiche
  avec `get_my_photographer_profile` et `update_my_photographer_profile`
  (mêmes règles : ni slug, ni statut, ni propriétaire modifiés ; une fiche
  publiée est modifiée immédiatement).
- `claim_my_photographer_profile` : rattache une ancienne fiche du site
  seulement si l’adresse du compte est **confirmée** et qu’**une seule**
  fiche sans propriétaire porte cette adresse ; sinon `ambiguous`, rien
  n’est modifié.
- `create_my_photographer_profile` : création idempotente (verrou par
  compte, renvoie la fiche existante en cas de nouvel envoi), propriétaire et
  e-mail de contact privé déterminés par le serveur (adresse confirmée),
  statut initial `pending`, même limite de deux fiches par adresse et par
  jour, refus si une ancienne fiche doit d’abord être rattachée.
- Les deux fonctions refusent les sessions de récupération de mot de passe.
- Migration `20261216100000_photos_photographe_mobile.sql` (portfolio
  mobile, à appliquer plus tard) : index unique sur
  `photographer_photos.object_path`, `attach_my_photographer_photo`
  (propriétaire et session normale, chemin strict
  `photographers/<fiche>/<uuid>.(jpg|png|webp)`, objet réellement téléversé
  par ce compte, URL publique calculée depuis l’émetteur du jeton, six photos
  au plus sous verrou, idempotente, règle de visibilité du site) et
  `detach_my_photographer_photo` (retrait par le propriétaire, renvoie le
  chemin à nettoyer). `add_my_photographer_photo` et
  `remove_my_photographer_photo` restent utilisées par le site.
- Migration `20261216110000_ordre_photos_photographe.sql` (ordre du
  portfolio, à appliquer plus tard) : contrainte unique
  `(photographer_id, display_order)` rendue `deferrable initially immediate`
  (échanges en une instruction, comportement inchangé ailleurs) et
  `reorder_my_photographer_photos(p_expected_ids, p_ordered_ids)` :
  propriétaire en session normale, verrou commun aux ajouts et retraits
  mobiles et lignes verrouillées, liste exacte des photos (une fois chacune),
  positions compactées 0..n-1, résultats `saved`, `unchanged` (répétition)
  ou `conflict` (galerie changée depuis l’ordre de départ). La couverture
  publique reste la première photo approuvée dans `display_order`
  (`list_public_photographers` et RPC mobiles).

## Avis sur les photographes depuis l’application mobile

- Migration `20261216120000_avis_photographes_mobile.sql` (à appliquer
  plus tard). Parcours web inchangé ; mêmes table, statut initial
  (`pending`) et file de modération (`admin_review_photographer_review`).
- `photographer_reviews` : colonnes facultatives `author_user_id` (remis à
  null à la suppression du compte) et `submission_key` (unique par auteur,
  anti-doublon), jamais exposées publiquement.
- `get_public_photographer_review_summary` (moyenne et total des avis
  approuvés, aucune ligne si la fiche n’est pas publiée) et
  `list_public_photographer_reviews_page` (avis approuvés, plus récent
  d’abord, 20 au plus, champs d’affichage uniquement).
- `create_my_photographer_review` : session normale, adresse confirmée
  déterminée par le serveur (réservée à la modération), fiche publiée, refus
  sur sa propre fiche, règles du site (note 1 à 5, commentaire 10 à 800, nom
  80), 3 avis par heure et un par jour sur une même fiche, idempotent par clé
  de tentative.

## Modération des avis photographes (site et application)

- Migration `20261216130000_decision_avis_photographes.sql` (à appliquer
  plus tard) : `admin_decide_pending_photographer_review(p_review_id,
  p_decision)` — équipe en AAL2, avis verrouillé, statut « en attente »
  contrôlé, décision et journal dans la même transaction ; même décision
  rejouée → `already_applied` sans seconde trace ; avis déjà traité →
  `already_reviewed` avec le statut à jour, rien n’est écrasé.
- Le traitement des avis en attente du site (`/admin/avis`) et de
  l’application passe par ce même chemin
  (`src/features/photographers/server/review-decision.ts`), qui invalide
  `/admin/avis`, `/admin` et `/photographes` (layout). La suppression
  définitive et `admin_review_photographer_review` restent inchangées.
- API mobile (mêmes protections que `/api/admin/mobile`, rôle et MFA
  vérifiés à chaque requête, session du modérateur) :
  `GET /api/admin/mobile/photographer-reviews` (file paginée),
  `GET …/photographer-reviews/[id]` (détail),
  `POST …/photographer-reviews/[id]/decision` (`approved` ou `rejected`).
  Ni e-mail, ni compte de l’auteur, ni clé de soumission dans les réponses.

## Validation des fiches photographes (administration mobile)

- API (mêmes protections que `/api/admin/mobile` : rôle et MFA vérifiés à
  chaque requête, session du modérateur) :
  `GET /api/admin/mobile/photographers` (fiches en attente, paginées),
  `GET …/photographers/[id]` (détail et portfolio dans l’ordre),
  `POST …/photographers/[id]/decision` (`published` ou `rejected`, note
  interne facultative de 2 000 caractères au plus).
- Ni e-mail de contact, ni propriétaire, ni note interne dans les réponses.
- Décision via `admin_review_photographer` existant (aucune migration) :
  fiche verrouillée, doit être en attente ; la trace du journal est écrite
  par le déclencheur `audit_state_change` avec l’identité du modérateur.
  Fiche déjà traitée : l’état réel est relu ; même décision → succès sans
  seconde trace, décision différente → 409 avec l’état conservé.
- La publication approuve aussi les photos encore en attente (comme le
  site). Pages invalidées : `/`, `/photographes` (layout), la fiche
  publique, `/admin`, `/admin/photographes` et la fiche d’administration.
- Masquage et remise en ligne depuis l’application :
  `GET …/photographers?state=pending|published|hidden` (filtres paginés),
  `POST …/photographers/[id]/visibility` (`state` : `published` ou
  `hidden`, `expectedVersion` : `version` lue dans le détail). Migration
  `20261217100000_visibilite_photographes_mobile.sql` (à appliquer) :
  `admin_set_photographer_visibility` compare sous verrou la version lue
  (`updated_at`) et l’état réel ; relance identique → `already_applied`
  sans seconde trace ; fiche modifiée depuis → 409, rien n’est écrit, même
  si elle est revenue à son statut initial. Seules les transitions
  `published ↔ hidden` sont permises ; règles de transition et journal
  existants. Profil, slug, photos, avis et leurs statuts sont conservés ;
  une remise en ligne ne réaffiche que les photos déjà approuvées.
  `admin_set_photographer_state` (site) est inchangée.
- Modération photo par photo depuis l’application :
  `POST …/photographers/[id]/photos/[photoId]/moderation` (`state` :
  `approved` ou `hidden`, `expectedVersion` : `version` de la photo lue dans
  le détail). Migration `20261217110000_moderation_photos_photographe_mobile.sql`
  (à appliquer) : colonne `photographer_photos.moderation_version`, augmentée
  par déclencheur à chaque changement de statut (site, publication initiale,
  application) ; `admin_moderate_photographer_photo` vérifie sous verrou que
  la photo appartient à la fiche, compare version et état réel, et n’écrit
  que le statut et la trace du journal. Relance identique →
  `already_applied` sans seconde trace ; photo modifiée depuis → 409.
  Fichier, URL, ordre et statut de la fiche conservés ; la couverture
  publique reste la première photo approuvée dans l’ordre.
  `admin_set_photographer_photo_state` (site) est inchangée.
- Suppression définitive depuis l’application :
  `POST …/photographers/[id]/deletion` (`expectedVersion` : `deletionVersion`
  du détail, `requestKey` : UUID stable de la demande) et
  `GET …/photographers/[id]/deletion?version=…&key=…` (résultat après une
  coupure, ne supprime jamais). Migration
  `20261217120000_suppression_photographe_mobile.sql` (à appliquer) :
  `admin_delete_photographer_checked` vérifie sous verrous (clé, portfolio,
  fiche) la version affichée (fiche + portfolio), retrouve le résultat d’une
  demande rejouée sans seconde trace, puis enregistre trace, demande et
  suppression dans la même transaction (photos et avis par cascade, compte
  conservé). Chemins des fichiers lus en base et limités à
  `photographers/<id>/` ; le serveur nettoie ensuite le bucket
  `photographer-photos` et conserve l’état du nettoyage
  (`private.photographer_deletion_requests`) pour le reprendre sans rejouer
  la suppression. `admin_delete_photographer` (site) est inchangée.

## Suppression de sa fiche photographe (application mobile)

- `POST /api/account/mobile/photographer` (`photographerId`,
  `expectedVersion`, `requestKey`) et `GET …?photographerId=…&version=…&key=…`
  (résultat après une coupure, ne supprime jamais). Jeton vérifié : le compte
  vient du serveur ; l’identifiant ne sert qu’à confirmer la fiche visée.
- Migration `20261217130000_suppression_fiche_proprietaire_mobile.sql` (à
  appliquer après `20261217120000`) : `get_my_photographer_deletion_target`,
  `delete_my_photographer_profile_checked` (session normale du propriétaire,
  propriété et version fiche + portfolio vérifiées sous verrou, clé de
  demande, trace `owner_deleted` et suppression dans la même transaction),
  `my_photographer_deletion_status`, et
  `service_record_photographer_deletion_cleanup` (rôle de service).
- Le nettoyage du bucket `photographer-photos` (dossier `photographers/<id>/`
  uniquement) se fait après la suppression avec la clé de service, côté
  serveur ; sans `SUPABASE_SERVICE_ROLE_KEY`, la fiche est supprimée et le
  nettoyage reste noté « à faire » pour une reprise. Compte, favoris et
  profil conservés. `delete_my_photographer_profile` (site, suppression du
  compte entier) est inchangée.

## « Mes avis » (application mobile)

- Avis du compte : `photographer_reviews.author_user_id = auth.uid()`. Les
  anciens avis du site sans auteur lié n’y figurent pas (aucun
  rapprochement par nom ni par e-mail).
- Migration `20261217150000_mes_avis_mobile.sql` (à appliquer) :
  `list_my_photographer_reviews` (plus récents d’abord, curseur
  `created_at` + `id`), `get_my_photographer_review` (relecture) et
  `delete_my_photographer_review` (session normale, propriété vérifiée sous
  le verrou de ligne utilisé par la modération, trace `author_deleted`,
  réponse neutre `unavailable` si l’avis est introuvable ou d’un autre
  compte). Ni e-mail, ni note interne, ni clé de soumission ; slug du
  photographe seulement si sa fiche est publiée.
- Retrait depuis l’application : `DELETE /api/account/mobile/reviews/[id]`
  (jeton vérifié), qui actualise ensuite l’annuaire, la fiche publique
  (liste, moyenne, nombre d’avis), l’accueil et `/admin/avis`.

## Reprise automatique du nettoyage des photos (fiches supprimées)

- File : `private.photographer_deletion_requests` (suppressions mobiles par
  l’équipe et par le propriétaire). Seules les demandes dont la suppression
  en base est confirmée et dont le nettoyage est `pending` ou `incomplete`
  sont reprises. La reprise ne supprime jamais de fiche et n’écrit jamais
  dans `moderation_actions`.
- Migration `20261217140000_reprise_nettoyage_photographes.sql` (à appliquer
  après `20261217130000`) : bail par demande (`claim_photographer_cleanup`,
  `service_claim_photographer_cleanups` avec `SKIP LOCKED`), résultat
  accepté seulement du détenteur du bail (`complete_photographer_cleanup`),
  bail expiré → demande de nouveau disponible, délai croissant après un
  échec (15 min, 30 min, 1 h… 24 h max). Les anciennes fonctions
  `*_record_photographer_deletion_cleanup` sont désactivées.
- Nettoyage (`src/features/photographers/server/photographer-cleanup.ts`) :
  fiche confirmée absente par la base avant tout ; bucket
  `photographer-photos`, dossier exact `photographers/<id>/` ; dossier relu
  page par page depuis le début (100 objets par page, 50 pages max par
  tentative) ; fichier absent = nettoyé ; `done` seulement si le dossier est
  relu vide ; erreur de lecture → à reprendre. Sous-dossier inattendu :
  jamais supprimé, la demande reste `incomplete`.
- Tâche planifiée : `GET /api/internal/photographer-cleanup` (Vercel Cron,
  `vercel.json`), `Authorization: Bearer <CRON_SECRET>`, 10 demandes par
  passage, réponse et journaux limités à des compteurs globaux.
- Fréquence : `17 4 * * *` (une fois par jour, compatible avec le plan
  Hobby de Vercel). Sur un plan Pro, passer à `17 * * * *` (toutes les
  heures) pour profiter du délai de 15 min entre échecs.
- Secrets (serveur uniquement) : `CRON_SECRET` (32 caractères au moins) et
  `SUPABASE_SERVICE_ROLE_KEY`.
- Ordre : appliquer la migration, définir `CRON_SECRET` dans Vercel
  (Production), puis déployer ; la tâche est créée au déploiement de
  production. Un changement de `CRON_SECRET` n’est pris en compte qu’au
  déploiement suivant.

## Administration mobile : avis publiés, spots, propositions du compte

- Migration `20261225100000_propositions_du_compte.sql` :
  `list_my_proposals` (session normale) — propositions dont l’adresse a été
  confirmée par leur lien ET égale à l’adresse confirmée du compte.
- Migration `20261225110000_avis_publies_mobile.sql` :
  `photographer_reviews.moderation_version` (déclencheur) et
  `admin_set_photographer_review_visibility` (approved ↔ hidden, version
  comparée sous verrou). Routes : `GET …/photographer-reviews?state=…`,
  `POST …/photographer-reviews/[id]/visibility`.
- Migration `20261225120000_visibilite_spots_mobile.sql` :
  `admin_set_spot_visibility` (published ↔ hidden, note obligatoire, même
  trace que `admin_change_spot_state`, version `updated_at`, jamais un spot
  sensible republié en position exacte). Routes :
  `GET /api/admin/mobile/spots?state=…`, `GET …/spots/[id]`,
  `POST …/spots/[id]/visibility`.
- Tests SQL : `supabase/tests/database/*.test.sql` (pgTAP), dont
  `photographers_moderation_mobile`, `my_proposals_account`,
  `reviews_published_mobile` et `spots_visibility_mobile`.

## Administration mobile : retraits, modification, création et suppression de spots

- Demandes de retrait : `GET /api/admin/mobile/withdrawals`,
  `GET …/withdrawals/[id]` (sans e-mail ni note interne),
  `POST …/withdrawals/[id]/decision` (fonction du site
  `admin_review_withdrawal_request`, relance identique sans nouvelle trace,
  demande déjà close → 409).
- Migration `20261225130000_spots_admin_mobile.sql` :
  `admin_update_spot_checked` (version `updated_at` sous verrou, puis
  `admin_update_spot` + `admin_set_spot_address`), `admin_create_spot_once`
  (clé de demande, `private.spot_creation_requests`, sans doublon),
  `admin_delete_spot_checked` (administrateurs, version, clé,
  `private.spot_deletion_requests`), `admin_spot_deletion_status` (lecture
  seule) et `admin_record_spot_deletion_cleanup` (état du nettoyage du
  stockage). Un emplacement sensible n’est jamais en position exacte (règle
  ajoutée aussi aux actions du site).
- Routes : `GET …/spots/[id]/form`, `POST …/spots/[id]/edit`,
  `POST …/spots/new`, `POST` et `GET …/spots/[id]/delete`.
- Migration `20261225140000_propositions_du_compte_pages.sql` :
  `list_my_proposals_page` (curseur date d’envoi + numéro de suivi).
- Tests : `spots_admin_mobile.test.sql`, `my_proposals_pages.test.sql`
  (pgTAP), `src/app/api/admin/mobile/spots-withdrawals.test.ts` (Vitest).
- Correctif de la migration historique `20261015090000` : voir
  `docs/migration-20261015090000-correctif.md`.

## Rattachement durable des propositions au compte

- Migration `20261225150000_propositions_proprietaire.sql` :
  `proposals.owner_user_id` (compte du jeton vérifié, jamais l'adresse
  saisie, non modifiable), `create_my_proposal`, accès du compte
  (`list_my_proposals`, `list_my_proposals_page`, `get_my_proposal_statuses`,
  `reply_to_my_proposal_request`), notifications au propriétaire seulement,
  adresse des e-mails de modération (`admin_get_proposal_contact`), suivi par
  numéro + adresse fermé pour une proposition rattachée dont l'adresse n'est
  plus celle du propriétaire, audit `admin_audit_legacy_notifications`.
- Migration `20261225160000_notifications_destinataire_verifie.sql` :
  notification lisible seulement si son destinataire est le propriétaire
  durable (`user_notifications.recipient_verified_at`) ; anciennes
  notifications par adresse conservées pour l'audit mais exclues de la
  liste, du compteur, de l'ouverture, du marquage, de la lecture directe
  (RLS) et du push. Test : `notifications_verified_recipient.test.sql`.
- `POST /api/propositions` : avec `Authorization: Bearer`, création rattachée
  au compte ; sans jeton (formulaire web), inchangée.
- Tests : `proposals_owner_accounts.test.sql` (deux comptes, changement et
  reprise d'adresse), `src/app/api/propositions/route.test.ts`.
- Livraison (ordre des migrations, déploiement, APK) :
  `docs/livraison-25-12.md`.

## Notifications des contributeurs (application mobile)

- Table `public.user_notifications`, créée uniquement par le déclencheur
  `proposals_notify_contributor` après un vrai changement d’état d’une
  proposition : demande de précisions (`changes_requested`, une par demande),
  publication (`approved`), refus (`rejected`), doublon (`duplicate`). La
  réponse du contributeur et les autres transitions ne créent rien ; aucune
  notification rétroactive.
- Destinataire : le compte dont l’adresse **confirmée** correspond à
  `contributor_email`. Clé `event_key` unique par compte : une décision
  rejouée ne crée pas de doublon.
- Contenu court (titre, message avec le nom de la proposition) : jamais de
  note interne, de demande ou de réponse complète, de coordonnée ni de jeton.
- RLS : lecture de ses seules lignes ; aucune écriture directe. Lecture et
  marquage par RPC fondées sur `auth.uid()` : `list_my_notifications`
  (pagination, 50 au plus), `count_my_unread_notifications`,
  `mark_my_notification_read`, `mark_all_my_notifications_read`. Une session
  de récupération de mot de passe est refusée. Suppression en cascade avec le
  compte.
- Pas encore de notification push. Le site visible des visiteurs ne change pas.
- Tests : `supabase/tests/database/user_notifications.test.sql`.

## Notifications push (application mobile)

- Migration `20261211130000_notifications_push.sql` :
  `private.push_installations` (installation aléatoire de l'application,
  compte propriétaire, jeton Expo, plateforme, actif/désactivé, dates ; une
  installation = un compte, un jeton = une ligne active ; suppression en
  cascade avec le compte) et `private.push_deliveries` (une livraison par
  notification et installation). Schéma privé : jetons jamais exposés,
  inaccessibles à l'équipe de modération.
- RPC de l'application (`auth.uid()`, récupération refusée) :
  `register_push_installation`, `disable_push_installation`,
  `get_push_installation_state`, `get_my_notification`. RPC du rôle service :
  `claim_push_deliveries`, `complete_push_deliveries`.
- Edge Function `supabase/functions/send-mobile-notification` : vérifie le
  secret, valide le webhook, réserve les livraisons, envoie par lots de 100
  à l'API Expo Push un contenu générique, désactive les jetons
  `DeviceNotRegistered`, laisse en attente les échecs temporaires. Aucun
  jeton journalisé.

### Configuration à faire plus tard (rien n'est déployé)

1. Appliquer les migrations `20261211120000_notifications_utilisateur.sql`
   puis `20261211130000_notifications_push.sql` (`npx supabase db push`).
2. Secrets de la fonction :
   `npx supabase secrets set PUSH_WEBHOOK_SECRET=<32+ caractères aléatoires>`
   et, si la sécurité renforcée des push est activée sur le compte Expo,
   `EXPO_ACCESS_TOKEN=<jeton Expo>`. `SUPABASE_URL` et
   `SUPABASE_SERVICE_ROLE_KEY` sont fournis automatiquement.
3. Déploiement :
   `npx supabase functions deploy send-mobile-notification --no-verify-jwt`
   (authentification par secret d'en-tête ; `verify_jwt = false` aussi dans
   `supabase/config.toml`).
4. Database Webhook (Dashboard → Database → Webhooks → Create) : schéma
   `public`, table `user_notifications`, évènement `INSERT` uniquement, type
   « Supabase Edge Functions » (ou HTTP POST) vers
   `https://<ref>.supabase.co/functions/v1/send-mobile-notification`, en-tête
   `x-spotride-webhook-secret: <PUSH_WEBHOOK_SECRET>`. Le webhook est
   asynchrone : une panne du service push n'annule jamais la notification
   interne ni la décision de modération.

## Démarrage rapide

Prérequis : Node.js 22 et Docker.

```bash
npm install
npm run db:start
cp .env.example .env.local
npm run dev
```

Sans Supabase, `npm run dev` affiche automatiquement les données fictives
embarquées. La procédure complète, dont la création du premier administrateur,
est décrite dans [Développement local](docs/developpement-local.md).
