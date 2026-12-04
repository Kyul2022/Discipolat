# Discipolat

Suivi des disciples : inscription, présences aux programmes, suivi hebdomadaire, statuts, espace superviseur.

## Comment c'est construit

| Partie | Fichiers | Où elle tourne |
|---|---|---|
| **Page** (icône sur le téléphone, ouverture hors ligne de la coquille) | `index.html`, `classique.html`, `sw.js`, `manifest.webmanifest`, `icons/`, `config.js` | GitHub Pages : https://kyul2022.github.io/Discipolat/ |
| **Données** | `supabase/migrations/` | Postgres (Supabase). La page appelle la fonction `appel` avec la clé anonyme. |
| **Ancien script** | `discipolat/*.gs`, `discipolat/Index.html` | Reste dans le dépôt. La page ne l'appelle plus, et la publication Pages ne l'envoie pas. |

`classique.html` renvoie vers `index.html`.

Le code à 4 chiffres reste celui du disciple ou du superviseur. Il n'est pas le mot de passe du compte de connexion : ce mot de passe est un secret à usage unique, créé à chaque entrée, que la page ne montre pas.

**Attention :** `github.io` est bloqué chez certains opérateurs mobiles. Si un disciple n'arrive pas à ouvrir l'application, c'est la première chose à vérifier (essayer en Wi-Fi ou avec un autre opérateur).

## Relier la base

La page ne contient ni adresse ni clé. Au moment de la publication, GitHub Actions écrit `config.js` à partir des **variables** du dépôt. C'est vous qui mettez les valeurs, dans **Settings → Secrets and variables → Actions → Variables** :

- `SUPABASE_URL`
- `SUPABASE_ANON_KEY`

Ne les commitez pas. La page n'utilise que la clé anonyme.

`SUPABASE_SERVICE_ROLE` ne va pas dans la page. C'est un **secret** GitHub Actions (Settings → Secrets and variables → Actions → Secrets), utilisé seulement par le script d'import. Ne le commitez pas et ne le collez pas dans le chat.

## Copier les lignes du classeur

Le classeur n'est pas public : l'export CSV répond 401. Deux fichiers SQL sont à exécuter dans l'éditeur (le schéma, puis `supabase/migrations/20261204091000_import_feuille.sql`). Ensuite, sur votre machine, avec les valeurs seulement dans l'environnement :

```bash
SHEET_ID=… SUPABASE_URL=… SUPABASE_SERVICE_ROLE=… node scripts/importer-feuille.mjs
```

`SHEET_ID` est celui déjà utilisé par Apps Script. S'il reste illisible, exportez les 9 onglets en CSV (`Disciples.csv`, `Suivi.csv`, `Presences.csv`, `Programmes.csv`, `Parametres.csv`, `Reglages.csv`, `Absences.csv`, `Historique_Statuts.csv`, `Corrections.csv`) et lancez avec `SHEET_CSV_DIR` à la place de `SHEET_ID`.

Le script reprend les hash de code tels quels (le code à 4 chiffres continue de marcher) et ignore la colonne Jeton. `--compter` affiche les totaux sans écrire. Les semaines déjà enregistrées gardent leur score. Un second lancement met à jour les mêmes lignes.

Puis, une fois, dans le projet Supabase :

1. Ouvrez l'éditeur SQL et exécutez `supabase/migrations/20261203230000_discipolat.sql`.
2. Toujours dans l'éditeur, connecté comme `postgres` : `select public.definir_cle_superviseur('une cle d au moins 8 caracteres');`
3. Dans Authentication → Providers → Email, désactivez **Confirm email**. Sinon l'inscription ne reçoit pas de session.
4. Ouvrez l'application avec `?espace=` suivi de cette clé, une seule fois, sur le téléphone du superviseur. Le premier code à 4 chiffres devient le code superviseur.

Les semaines et la clôture du dimanche à 20 h utilisent le fuseau **Africa/Douala**.

Sur un projet Supabase déjà utilisé par d'autres applications, ces tables ne doivent pas déjà exister : `disciples`, `suivi`, `presences`, `programmes`, `parametres`, `reglages`, `absences`, `historique_statuts`, `corrections`.

## Mettre à jour

Chaque modification de `main` est publiée sur GitHub Pages par `.github/workflows/pages.yml`. Le site publié contient la page, pas les fichiers `.gs`.

## Historique

Ce dépôt reprend, avec leur historique, les fichiers de Discipolat du dépôt `mireillembonda-coder/discipolat` (branche `gh-pages`), sans les autres applications qui y étaient rangées. Les données étaient dans un Google Sheet lu par Apps Script. La page lit maintenant Postgres.
