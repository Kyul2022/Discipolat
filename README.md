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

Le superviseur se connecte depuis l'écran d'accueil avec l'identifiant `admin` et le code à 4 chiffres.

**Attention :** `github.io` est bloqué chez certains opérateurs mobiles. Si un disciple n'arrive pas à ouvrir l'application, c'est la première chose à vérifier (essayer en Wi-Fi ou avec un autre opérateur).

## Relier la base

La page ne contient ni adresse ni clé. Au moment de la publication, GitHub Actions écrit `config.js` à partir des **variables** du dépôt. C'est vous qui mettez les valeurs, dans **Settings → Secrets and variables → Actions → Variables** :

- `SUPABASE_URL`
- `SUPABASE_ANON_KEY`

Ne les commitez pas. La page n'utilise que la clé anonyme.

`SUPABASE_SERVICE_ROLE` ne va pas dans la page. C'est un **secret** GitHub Actions (Settings → Secrets and variables → Actions → Secrets), utilisé seulement par le script d'import. Ne le commitez pas et ne le collez pas dans le chat.

## Copier les lignes du classeur

Une fois les deux fichiers SQL exécutés dans l'éditeur, lancez l'action **Importer le classeur** (onglet Actions, sur `main`). Elle lit les 9 onglets et appelle `scripts/importer-feuille.mjs`. Elle ne publie pas la page.

Dans les réglages du dépôt, sans coller les valeurs ici :

- `SUPABASE_URL` : variable Actions, ou à défaut le secret du même nom
- `SUPABASE_SERVICE_ROLE` : secret Actions

Si l'un manque, l'action s'arrête sans afficher la valeur. Si les tables n'existent pas, elle le dit et n'applique pas le SQL. `20261203230000_discipolat.sql` n'est pas idempotent : ne le relancez pas si les tables existent. `20261204091000_import_feuille.sql` peut être relancé.

Les hash de code sont repris tels quels. La colonne Jeton, y compris `AdminJeton`, est ignorée. `SeuilActif`, `SeuilCritique`, `SemainesEssai` et `SemainesZone` vont dans `reglages`. `AdminPinHash`, `AdminPinSalt` et `CleSuperviseur` vont seulement dans `private.secrets`. Un numéro qui n'est pas au format camerounais est copié tel qu'il est dans le classeur. Deux fiches qui partagent un numéro reçoivent deux comptes : celle qui n'est pas « Non retenu » garde l'adresse tirée du numéro.

Puis, une fois, dans le projet Supabase :

1. Ouvrez l'éditeur SQL et exécutez `supabase/migrations/20261203230000_discipolat.sql`, puis `supabase/migrations/20261204091000_import_feuille.sql`.
2. Dans Authentication → Providers → Email, désactivez **Confirm email**. Sinon l'inscription ne reçoit pas de session.
3. Lancez l'action **Importer le classeur** sur `main`. Elle copie `AdminPinHash`, `AdminPinSalt` et `CleSuperviseur` dans `private.secrets` seulement, et seulement si la cellule est remplie. Une valeur vide n'est pas écrite.
4. Exécutez `supabase/migrations/20261211150000_login_admin_accueil.sql` dans l'éditeur SQL (il peut être relancé). Le superviseur se connecte ensuite depuis l'écran d'accueil avec l'identifiant `admin` et le code à 4 chiffres. Si `AdminPinHash` est vide, le premier code à 4 chiffres devient le code superviseur.

Les semaines et la clôture du dimanche à 20 h utilisent le fuseau **Africa/Douala**.

Sur un projet Supabase déjà utilisé par d'autres applications, ces tables ne doivent pas déjà exister : `disciples`, `suivi`, `presences`, `programmes`, `parametres`, `reglages`, `absences`, `historique_statuts`, `corrections`.

## Mettre à jour

Chaque modification de `main` est publiée sur GitHub Pages par `.github/workflows/pages.yml`. Le site publié contient la page, pas les fichiers `.gs`.

## Historique

Ce dépôt reprend, avec leur historique, les fichiers de Discipolat du dépôt `mireillembonda-coder/discipolat` (branche `gh-pages`), sans les autres applications qui y étaient rangées. Les données étaient dans un Google Sheet lu par Apps Script. La page lit maintenant Postgres.
