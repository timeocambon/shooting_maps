# Correctif de la migration historique `20261015090000_admin_set_spot_photo_state.sql`

Date : 25/12/2026. Statut : **modification locale, non commitée**, à valider.

## Problème constaté

Rejouer toutes les migrations sur une base neuve (`supabase db reset`,
base de recette, branche Supabase, tests pgTAP locaux) échouait sur cette
migration :

```
ERROR: cannot change return type of existing function
```

La fonction `public.admin_set_spot_photo_state(uuid, text)` existe déjà depuis
`20260904150000_compliance_tools.sql`, où elle renvoyait `uuid`. La migration
du 15/10 la recrée avec un autre type de retour : PostgreSQL refuse de changer
le type de retour avec `create or replace`.

## Modification apportée

Une seule ligne ajoutée avant le `create or replace` :

```sql
drop function if exists public.admin_set_spot_photo_state(uuid, text);
```

Le corps, les droits et le comportement de la fonction ne changent pas.

## Effet sur la production

**Aucun, et aucune action à faire en production.**

- La production a déjà la version du 15/10 de la fonction (migration déjà
  appliquée, enregistrée dans `supabase_migrations.schema_migrations`).
- Supabase CLI ne compare pas le contenu des migrations déjà appliquées :
  `supabase db push` ne rejoue pas ce fichier et ne signale pas d'écart.
- Ne **pas** rejouer ce fichier à la main en production : le `drop` supprimerait
  brièvement la fonction (le `create` qui suit la recrée dans la même
  transaction, mais rien ne le justifie).

Toute évolution future de cette fonction en production passe par une
**nouvelle** migration, jamais par une nouvelle modification de ce fichier.

## Vérification

- Base neuve locale (PostgreSQL 16 + PostGIS + pgTAP) : toutes les migrations
  s'appliquent dans l'ordre, puis `seed.sql`.
- `compliance_tools.test.sql` adapté au contrat actuel : la fonction renvoie
  l'état de la photo ; le résultat de la purge ne contient plus
  `expired_proposal_ids` (le fichier reste supprimé du stockage par la route
  de purge).

## Choix possible avant commit

Si l'équipe préfère ne jamais modifier une migration historique, l'autre
solution est de remettre le fichier d'origine et d'ajouter le `drop` dans une
migration datée **juste avant** (`20261015085900_…`). Le résultat sur une base
neuve est identique ; la production n'est pas concernée non plus.
