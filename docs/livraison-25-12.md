# Livraison du 25/12/2026 — migrations, déploiement, APK recette

Rien n'est appliqué ni déployé : la session n'a accès ni à Supabase, ni à
Vercel, ni aux dépôts Android (Google Maven, Gradle).

## 1. Migrations à appliquer, dans cet ordre

**À vérifier d'abord** : dans Git, les migrations à partir de
`20261211120000_notifications_utilisateur.sql` ne sont pas commitées. Les
notes précédentes les disent appliquées en production jusqu'à
`20261217150000_mes_avis_mobile.sql`, mais cette session n'a pas pu le
vérifier. Lancer `npx supabase migration list` : toute migration locale
absente du distant est à appliquer, dans l'ordre des dates.

En supposant `20261217150000_mes_avis_mobile.sql` déjà appliquée :

1. `20261225100000_propositions_du_compte.sql`
2. `20261225110000_avis_publies_mobile.sql`
3. `20261225120000_visibilite_spots_mobile.sql`
4. `20261225130000_spots_admin_mobile.sql`
5. `20261225140000_propositions_du_compte_pages.sql`
6. `20261225150000_propositions_proprietaire.sql` (rattachement durable)
7. `20261225160000_notifications_destinataire_verifie.sql` (anciennes
   notifications : destinataire vérifié uniquement)

Toutes additives. La 7 doit suivre la 6 dans le même déploiement. La 6 redéfinit, sans changer leur signature :
`list_my_proposals`, `list_my_proposals_page`, `lookup_proposal_statuses`,
`reply_to_proposal_request`, `list_my_notifications`, `get_my_notification`
et le déclencheur `private.notify_proposal_state_change`.

Commande (base de recette d'abord, puis production) :

```bash
cd shooting_maps
npx supabase link --project-ref <ref>
npx supabase db push --dry-run   # doit lister exactement les 7 fichiers (plus les éventuelles migrations manquantes)
npx supabase db push
npx supabase test db             # pgTAP, si la CLI a Docker
```

## 2. Ordre de déploiement

1. **Migrations** (section 1). L'ancien site reste compatible : le formulaire
   web utilise toujours `create_public_proposal`, inchangée. Les anciennes
   versions de l'application continuent le suivi par reçu ; « Mes
   propositions » du compte y devient vide jusqu'aux nouveaux envois connectés
   (plus aucun rattachement par adresse).
2. **Site** (Vercel). Routes nouvelles ou modifiées :
   - `POST /api/propositions` : accepte `Authorization: Bearer` (création
     rattachée au compte du jeton) ; sans jeton, inchangée ;
   - e-mails de modération (site et mobile) : adresse donnée par
     `admin_get_proposal_contact` ;
   - administration mobile : `withdrawals`, `spots/[id]/form|edit|delete`,
     `spots/new` (voir README du site).
   Le site exige les fonctions des migrations : ne jamais le déployer avant.
3. **Supabase Auth** : ajouter `spotride-recette://auth/callback**` aux
   Redirect URLs.
4. **APK recette** (section 4), installation sur le téléphone.
5. Plus tard, avec ton accord : build de production EAS.

## 3. Rattachement durable : règles et cas non attribuables

- Propriétaire = compte de la session vérifiée qui envoie depuis
  l'application (`owner_user_id`). Jamais l'adresse saisie. Non modifiable
  ensuite, même par l'équipe ; libéré (et daté) si le compte est supprimé.
- Le compte lit, suit et répond par `get_my_proposal_statuses` et
  `reply_to_my_proposal_request` (session normale ; session de récupération
  refusée ; propriété vérifiée à chaque appel).
- Suivi par numéro + adresse (reçu) : inchangé pour les propositions sans
  propriétaire. Pour une proposition rattachée, seulement si l'adresse de la
  proposition est encore l'adresse confirmée du propriétaire.
- Notifications : au propriétaire uniquement.
- **Anciennes propositions** : non rattachées. Aucune preuve d'origine
  indépendante de l'adresse n'existe en base (ni compte, ni appareil à
  l'envoi ; le secret d'envoi est effacé à la confirmation). Elles restent
  suivies par leur reçu, et ne créent plus de notification de compte.
- **Notifications déjà enregistrées** (ancienne règle, par adresse) :
  corrigé par la migration 7. Une notification n'est lisible que si son
  destinataire est le propriétaire durable de la proposition
  (`user_notifications.recipient_verified_at`, posé à la création). L'adresse
  actuelle ne suffit jamais. Les anciennes lignes restent en base pour
  l'audit, mais sont exclues de la liste, du compteur, de l'ouverture par
  identifiant, du marquage, de la lecture directe (RLS) et du push (leurs
  livraisons en attente sont closes : `unverified_recipient`). Pour les
  compter (administrateur, MFA) :
  `select * from public.admin_audit_legacy_notifications();`
- Limite : un compte connecté qui saisit une autre adresse que la sienne
  dans le formulaire ne suit pas ce reçu par adresse ; il suit la
  proposition par son compte, sur tous ses appareils.

## 3 bis. Configuration de l'APK de recette (vérifiée le 25/12, 14:55)

Variables publiques lues par l'application (noms seulement) :
`EXPO_PUBLIC_SUPABASE_URL`, `EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY`,
`EXPO_PUBLIC_SPOTRIDE_WEB_URL`, `EXPO_PUBLIC_MAP_STYLE_URL`.

- `spotride_app/.env.local` ne définit pas `EXPO_PUBLIC_SPOTRIDE_WEB_URL`.
  Sans elle, l'application utilise le site de production
  (`https://www.spot-ride.fr`, `web-config.ts`). Tant que ce site n'a pas
  les nouvelles routes, un APK de recette y créerait des propositions non
  rattachées au compte et les écrans d'administration recevraient des 404.
- À définir, pour le build local (`.env.local`) comme pour EAS
  (environnement `preview`), en cohérence :
  `EXPO_PUBLIC_SPOTRIDE_WEB_URL` = site déployé avec les nouvelles routes,
  `EXPO_PUBLIC_SUPABASE_URL` / `..._PUBLISHABLE_KEY` = le projet Supabase
  où les 7 migrations sont appliquées.
- Contrat vérifié hors ligne : les 39 routes et 32 fonctions appelées par
  l'application existent dans le site et les migrations actuels.

## 4. APK « Spotride Recette »

Projet natif généré et vérifié dans une copie de travail
(`APP_VARIANT=recette npx expo prebuild --platform android`) :
`applicationId 'com.spotride.mobile.recette'`, schéma `spotride-recette`,
release signée avec la clé de debug du modèle Expo (installable à côté de
Spotride, non publiable). Bundle JavaScript Hermes exporté sans erreur.

**Premier blocage reproductible** (Gradle 9.4.1 de ton ordinateur fourni hors
ligne pour passer le téléchargement du wrapper) :

```
cd android && ./gradlew assembleRelease
Plugin [id: 'org.gradle.toolchains.foojay-resolver-convention', version: '1.0.0']
was not found in any of the following sources
```

Dépôts refusés : `plugins.gradle.org`, `dl.google.com` (Google Maven :
Android Gradle Plugin 9.2.1, AndroidX), `repo.maven.apache.org`
(React Native `react-android`, Hermes, Kotlin). Aucune copie locale :
`~/.gradle` n'a pas de dossier `caches`, `~/.m2` ne contient rien d'Android.
Le SDK de ton ordinateur suffit (platform 37, build-tools 37.0.0,
NDK 27.1.12297006, CMake 3.22.1).

### Option A — compilation locale (machine avec réseau)

```bash
cd ~/Documents/projects/spotride_app
APP_VARIANT=recette npx expo prebuild --platform android --clean
cd android && ./gradlew assembleRelease
APK=app/build/outputs/apk/release/app-release.apk
~/Android/Sdk/build-tools/37.0.0/apksigner verify --print-certs "$APK"
~/Android/Sdk/build-tools/37.0.0/aapt2 dump badging "$APK" | head -1   # package: name='com.spotride.mobile.recette'
unzip -l "$APK" | grep index.android.bundle                          # bundle embarqué : démarre sans Metro
adb install "$APK"
adb shell am start -a android.intent.action.VIEW -d "spotride-recette://auth/callback"
```

### Option B — EAS (consomme du quota : à lancer avec ton accord)

Le profil `recette` (`eas.json`) utilise l'environnement EAS `preview` et
`APP_VARIANT=recette`. Variables à définir une fois (valeurs publiques de
l'application, jamais la clé `service_role`) :

```bash
cd ~/Documents/projects/spotride_app
eas env:create --environment preview --name EXPO_PUBLIC_SUPABASE_URL --value "<url>" --visibility plaintext
eas env:create --environment preview --name EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY --value "<clé publique>" --visibility plaintext
eas env:create --environment preview --name EXPO_PUBLIC_SPOTRIDE_WEB_URL --value "<url du site>" --visibility plaintext
eas env:create --environment preview --name EXPO_PUBLIC_MAP_STYLE_URL --value "<url du style>" --visibility sensitive
eas build -p android --profile recette
```

L'APK se télécharge depuis la page du build (lien affiché par la commande).
