# Mise en ligne — événements des associations

Préparé le 26/12/2026. Rien n'a été appliqué en production : ni migration, ni déploiement, ni commit.

## Ce qui part en ligne

| Élément | Fichier | Effet |
|---|---|---|
| Migration Supabase | `supabase/migrations/20261226100000_evenements_associations.sql` | Additive : 4 tables nouvelles (associations, membres, demandes d'accès, événements), fonctions publiques, organisateur et équipe ; journal élargi aux types `association`, `association_request`, `association_event`. |
| Routes d'administration | `src/app/api/admin/mobile/associations/**`, `src/app/api/admin/mobile/events/**` | Files « Accès association » et « Événements » de l'administration mobile (rôle, MFA, fréquence et journal existants). |
| Types | `src/lib/supabase/database.types.ts` | Signatures des nouvelles fonctions. |
| Application | `spotride_app` (JS uniquement) | Carte, Communauté, Compte, administration. Aucune dépendance native : pas de nouveau development build. |

## Ordre

1. **Migration d'abord**, sur le projet Supabase de production (même méthode que les 46 précédentes) :
   `npx supabase db push` depuis `shooting_maps` (projet déjà lié), puis vérifier la liste des migrations appliquées.
2. **Déploiement du site** (Vercel) : nécessaire seulement pour l'administration (files et décisions). La lecture publique, la demande d'accès et « Mes événements » passent directement par Supabase et fonctionnent dès l'étape 1.
3. **Application** : APK « Spotride Recette » déjà construit (`spotride_app/dist/Spotride-Recette.apk`) ; pour les magasins, un build EAS sera à décider séparément.

Retour arrière : la migration ne modifie aucune donnée existante. Retirer la fonctionnalité côté application suffit à la masquer ; les tables peuvent rester.

## Vérifications faites avant la mise en ligne

- 47 migrations rejouées sur un Postgres 16 local (avec un shim Supabase) ; 522 tests SQL, dont 68 nouveaux (`supabase/tests/database/association_events.test.sql`) :
  - une association ne peut ni lire, ni modifier, ni annuler les événements d'une autre ;
  - un événement en attente n'apparaît pas publiquement ;
  - publication, modification (remise en validation et retrait public), annulation, retrait par l'équipe et expiration à l'heure de fin mettent à jour la liste publique ;
  - refus et retrait exigent un motif ; MFA obligatoire pour l'équipe ; journal écrit à chaque décision.
- Site : lint, typecheck, 266 tests Vitest (dont 11 pour les nouvelles routes), compilation Next réussie.
- Application : lint, typecheck, 89 tests, exports Android et iOS.

## Recette après mise en ligne (comptes de test)

1. Compte A : Compte › « Demander un accès association » (nom, commune, lien https facultatif).
2. Équipe (MFA) : Compte › Administration › Accès association › accepter.
3. Compte A : Compte › « Mes événements » › Nouvel événement › aperçu › envoyer en validation.
4. Équipe : Administration › Événements › publier. Le point noir portant le jour du mois apparaît sur la carte ; l'événement apparaît dans Communauté › « Événements à venir ».
5. Compte A : modifier le lieu → message d'avertissement, l'événement disparaît de la carte jusqu'à la nouvelle validation.
6. Compte A : annuler → disparition immédiate. Un événement dont l'heure de fin passe disparaît seul, même carte ouverte.
7. Compte B (autre association) : l'événement de A n'est visible que publiquement, jamais dans son espace.
