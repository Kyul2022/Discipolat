/**
 * Copie les 9 onglets du classeur vers les tables Postgres.
 *
 *   SHEET_ID=… SUPABASE_URL=… SUPABASE_SERVICE_ROLE=… node scripts/importer-feuille.mjs
 *
 * Si l'export public du classeur est refusé, exportez les onglets en CSV
 * (mêmes noms : Disciples.csv, Suivi.csv, …) puis :
 *
 *   SHEET_CSV_DIR=… SUPABASE_URL=… SUPABASE_SERVICE_ROLE=… node scripts/importer-feuille.mjs
 *
 * --compter lit les lignes et affiche les totaux, sans écrire.
 * Aucune clé n'est écrite ici. Le secret ne va pas dans la page.
 */

import { readFile, readdir } from 'node:fs/promises';
import { join } from 'node:path';
import { randomBytes } from 'node:crypto';

const ONGLETS = [
  'Disciples', 'Suivi', 'Presences', 'Programmes', 'Parametres',
  'Reglages', 'Absences', 'Historique_Statuts', 'Corrections'
];

const SUIVI_FIXE = new Set([
  'Cle', 'Semaine', 'DiscipleId', 'Prenom', 'Score', 'DetailScore', 'Validation', 'DateValidation',
  'CommentaireSuperviseur', 'DerniereMaj', 'Cloture', 'AutresEnseignements', 'AutresProgrammes'
]);

const REGLAGES_PUBLICS = new Set(['SeuilActif', 'SeuilCritique', 'SemainesEssai', 'SemainesZone']);

export function parseCsv(texte) {
  const s = String(texte || '').replace(/^\uFEFF/, '').replace(/\r\n/g, '\n').replace(/\r/g, '\n');
  const rows = [];
  let row = [];
  let cur = '';
  let quote = false;
  for (let i = 0; i < s.length; i++) {
    const c = s[i];
    if (quote) {
      if (c === '"') {
        if (s[i + 1] === '"') { cur += '"'; i++; }
        else quote = false;
      } else cur += c;
    } else if (c === '"') quote = true;
    else if (c === ',') { row.push(cur); cur = ''; }
    else if (c === '\n') { row.push(cur); rows.push(row); row = []; cur = ''; }
    else cur += c;
  }
  if (cur.length || row.length) { row.push(cur); rows.push(row); }
  if (!rows.length) return [];
  const headers = rows[0].map((h) => h.trim());
  return rows.slice(1)
    .filter((r) => r.some((cell) => String(cell).trim() !== ''))
    .map((r) => {
      const o = {};
      headers.forEach((h, i) => {
        if (!h || h === 'Jeton' || h === 'AdminJeton') return;
        o[h] = r[i] == null ? '' : r[i];
      });
      return o;
    });
}

export function telephoneCm(p) {
  let c = String(p || '').replace(/\D/g, '');
  if (c.length === 14 && c.startsWith('00237')) c = c.slice(5);
  if (c.length === 12 && c.startsWith('237')) c = c.slice(3);
  return /^6\d{8}$/.test(c) ? c : '';
}

/** Même règle que private.email_import. Un numéro hors format est gardé tel quel. */
export function emailDisciple(telephone, id) {
  const tel = telephoneCm(telephone);
  if (tel) return 'd' + tel + '@auth.discipolat.invalid';
  const digits = String(telephone || '').replace(/\D/g, '');
  const local = digits || String(id || '').toLowerCase().replace(/[^a-z0-9]/g, '');
  if (!local) throw new Error('Numéro vide pour ' + (id || 'un disciple') + '.');
  return 'd' + local + '@auth.discipolat.invalid';
}

/**
 * Même règle que private.email_dans_lot.
 * Deux fiches avec le même numéro ont chacune un compte : user_id est unique.
 * La fiche qui n'est pas « Non retenu » garde l'adresse du numéro.
 */
export function emailsDuLot(disciples) {
  const groupes = new Map();
  for (const d of disciples) {
    const base = emailDisciple(d.telephone, d.id);
    if (!groupes.has(base)) groupes.set(base, []);
    groupes.get(base).push(d);
  }
  const out = new Map();
  for (const [base, rows] of groupes) {
    const tries = [...rows].sort((a, b) => {
      const ar = a.statut === 'Non retenu' ? 1 : 0;
      const br = b.statut === 'Non retenu' ? 1 : 0;
      if (ar !== br) return ar - br;
      const ai = String(a.id);
      const bi = String(b.id);
      if (ai < bi) return -1;
      if (ai > bi) return 1;
      return 0;
    });
    tries.forEach((d, i) => {
      if (i === 0) { out.set(d.id, base); return; }
      const slug = String(d.id || '').toLowerCase().replace(/[^a-z0-9]/g, '');
      if (!slug) throw new Error('Numéro en double sans identifiant.');
      const at = base.indexOf('@');
      out.set(d.id, base.slice(0, at) + '.' + slug + base.slice(at));
    });
  }
  return out;
}

function cell(row, nom) {
  return String(row[nom] == null ? '' : row[nom]).replace(/^'+/, '').trim();
}

export function payloadDepuisOnglets(onglets) {
  const disciples = (onglets.Disciples || []).map((r) => ({
    id: cell(r, 'Id'),
    prenom: cell(r, 'Prenom'),
    nom: cell(r, 'Nom'),
    telephone: cell(r, 'Telephone'),
    statut: cell(r, 'Statut'),
    dateInscription: cell(r, 'DateInscription'),
    dateValidation: cell(r, 'DateValidation'),
    finEssai: cell(r, 'FinEssai'),
    dateConfirmation: cell(r, 'DateConfirmation'),
    dateDernierStatut: cell(r, 'DateDernierStatut'),
    pinHash: cell(r, 'PinHash'),
    pinSalt: cell(r, 'PinSalt'),
    note: cell(r, 'NoteSuperviseur'),
    eglise: cell(r, 'Eglise'),
    baptise: cell(r, 'Baptise'),
    formations: cell(r, 'Formations'),
    familleImpact: cell(r, 'FamilleImpact'),
    familleDisciples: cell(r, 'FamilleDisciples'),
    star: cell(r, 'Star')
  }));
  const suivi = (onglets.Suivi || []).map((r) => {
    const cases = {};
    Object.keys(r).forEach((h) => {
      if (!SUIVI_FIXE.has(h) && h !== 'Jeton') cases[h] = /^(true|1|oui|vrai)$/i.test(cell(r, h));
    });
    return {
      cle: cell(r, 'Cle'),
      semaine: cell(r, 'Semaine'),
      discipleId: cell(r, 'DiscipleId'),
      prenom: cell(r, 'Prenom'),
      score: cell(r, 'Score'),
      detail: cell(r, 'DetailScore'),
      validation: cell(r, 'Validation'),
      dateValidation: cell(r, 'DateValidation'),
      commentaire: cell(r, 'CommentaireSuperviseur'),
      derniereMaj: cell(r, 'DerniereMaj'),
      cloture: cell(r, 'Cloture'),
      autresEnseignements: cell(r, 'AutresEnseignements'),
      autresProgrammes: cell(r, 'AutresProgrammes'),
      cases
    };
  });
  const presences = (onglets.Presences || []).map((r) => ({
    cle: cell(r, 'Cle'), semaine: cell(r, 'Semaine'), discipleId: cell(r, 'DiscipleId'),
    prenom: cell(r, 'Prenom'), programmeId: cell(r, 'ProgrammeId'),
    present: cell(r, 'Present'), alHeure: cell(r, 'AlHeure'), derniereMaj: cell(r, 'DerniereMaj')
  }));
  const programmes = (onglets.Programmes || []).map((r) => ({
    id: cell(r, 'Id'), nom: cell(r, 'Nom'), type: cell(r, 'Type'), horaire: cell(r, 'Horaire'),
    date: cell(r, 'Date'), semaine: cell(r, 'Semaine'), actif: cell(r, 'Actif'),
    ordre: cell(r, 'Ordre'), eglise: cell(r, 'Eglise')
  }));
  const parametres = (onglets.Parametres || []).map((r) => ({
    id: cell(r, 'Id'), libelle: cell(r, 'Libelle'), type: cell(r, 'Type'),
    elements: cell(r, 'Elements'), joursPrevus: cell(r, 'JoursPrevus'),
    poids: cell(r, 'Poids'), actif: cell(r, 'Actif'), ordre: cell(r, 'Ordre')
  }));
  const reglages = (onglets.Reglages || [])
    .map((r) => ({ cle: cell(r, 'Cle'), valeur: cell(r, 'Valeur') }))
    .filter((r) => r.cle && r.cle !== 'AdminJeton' && r.cle !== 'Jeton');
  const absences = (onglets.Absences || []).map((r) => ({
    id: cell(r, 'Id'), dateDemande: cell(r, 'DateDemande'), discipleId: cell(r, 'DiscipleId'),
    prenom: cell(r, 'Prenom'), semaine: cell(r, 'Semaine'), critere: cell(r, 'Critere'),
    element: cell(r, 'Element'), libelle: cell(r, 'Libelle'), motif: cell(r, 'Motif'),
    precision: cell(r, 'Precision'), etat: cell(r, 'Etat'), dateDecision: cell(r, 'DateDecision')
  }));
  const historique = (onglets.Historique_Statuts || []).map((r) => ({
    date: cell(r, 'Date'), discipleId: cell(r, 'DiscipleId'), prenom: cell(r, 'Prenom'),
    ancien: cell(r, 'AncienStatut'), nouveau: cell(r, 'NouveauStatut'),
    origine: cell(r, 'Origine'), motif: cell(r, 'Motif')
  }));
  const corrections = (onglets.Corrections || []).map((r) => ({
    date: cell(r, 'Date'), discipleId: cell(r, 'DiscipleId'), semaine: cell(r, 'Semaine'),
    critere: cell(r, 'Critere'), ancienne: cell(r, 'AncienneValeur'), nouvelle: cell(r, 'NouvelleValeur')
  }));
  return { disciples, suivi, presences, programmes, parametres, reglages, absences, historique, corrections };
}

async function lireCsvDir(dir) {
  const out = {};
  for (const nom of ONGLETS) {
    out[nom] = parseCsv(await readFile(join(dir, nom + '.csv'), 'utf8'));
  }
  return out;
}

async function lireClasseur(id) {
  const out = {};
  for (const nom of ONGLETS) {
    const url = 'https://docs.google.com/spreadsheets/d/' + encodeURIComponent(id)
      + '/gviz/tq?tqx=out:csv&sheet=' + encodeURIComponent(nom);
    const rep = await fetch(url, { redirect: 'manual' });
    const texte = await rep.text();
    if (rep.status === 401 || rep.status === 403 || (rep.status >= 300 && rep.status < 400)
        || texte.startsWith('<') || texte.startsWith('<!')) {
      throw Object.assign(new Error(
        'Le classeur n\'est pas lisible (export CSV refusé). Exportez les 9 onglets en CSV et relancez avec SHEET_CSV_DIR.'
      ), { code: 'SHEET_PRIVE' });
    }
    if (!rep.ok) throw new Error('Export CSV refusé (' + rep.status + ') pour l\'onglet ' + nom + '.');
    out[nom] = parseCsv(texte);
  }
  return out;
}

function exiger(nom) {
  const v = process.env[nom];
  if (!v || !String(v).trim()) {
    throw new Error('Il manque ' + nom + ' dans l\'environnement. Aucune valeur n\'est écrite dans le dépôt.');
  }
  return String(v).trim();
}

function rediger(texte, cle) {
  let s = String(texte || '');
  if (cle) s = s.split(cle).join('[clef]');
  const adresse = process.env.SUPABASE_URL || '';
  if (adresse) s = s.split(adresse).join('[adresse]');
  return s
    .replace(/eyJ[A-Za-z0-9._-]+/g, '[clef]')
    .replace(/[A-Za-z0-9._%+-]+@auth\.discipolat\.invalid/gi, '[compte]')
    .replace(/(?<!\d)\d{6,12}(?!\d)/g, '[numero]');
}

async function appel(cible, options) {
  try {
    return await fetch(cible, options);
  } catch (e) {
    throw new Error('Le projet Supabase ne répond pas.');
  }
}

async function verifierSchema(url, cle) {
  const base = url.replace(/\/$/, '');
  const headers = { apikey: cle, authorization: 'Bearer ' + cle, accept: 'application/json' };
  const table = await appel(base + '/rest/v1/disciples?select=id&limit=0', { headers });
  const tableBody = await table.text();
  if (table.status === 401 || table.status === 403) {
    throw new Error('Accès refusé. Le secret de service ne convient pas.');
  }
  if (table.status === 404 || /PGRST205|Could not find the table/i.test(tableBody)) {
    throw new Error('Les tables Discipolat sont absentes. Dans l\'éditeur SQL, exécutez dans l\'ordre supabase/migrations/20261203230000_discipolat.sql puis supabase/migrations/20261204091000_import_feuille.sql. Le premier n\'est pas idempotent : ne le relancez pas si les tables existent déjà. Le second peut être relancé.');
  }
  if (!table.ok) throw new Error('Lecture des tables refusée (' + table.status + ').');
  const fn = await appel(base + '/rest/v1/rpc/importer_feuille', {
    method: 'POST',
    headers: { ...headers, 'content-type': 'application/json' },
    body: '{"p":null}'
  });
  const fnBody = await fn.text();
  if (fn.status === 404 || /PGRST202|Could not find the function/i.test(fnBody)) {
    throw new Error('La fonction d\'import est absente. Exécutez supabase/migrations/20261204091000_import_feuille.sql dans l\'éditeur SQL. Ce fichier est idempotent.');
  }
  if (!/Import vide/.test(fnBody)) {
    throw new Error('Import indisponible (' + fn.status + '). ' + rediger(fnBody, cle).slice(0, 180));
  }
}

async function creerComptes(url, cle, disciples) {
  let crees = 0;
  let deja = 0;
  const emails = emailsDuLot(disciples);
  for (const d of disciples) {
    const email = emails.get(d.id);
    if (!email) throw new Error('Numéro vide pour ' + (d.id || 'un disciple') + '.');
    const rep = await appel(url.replace(/\/$/, '') + '/auth/v1/admin/users', {
      method: 'POST',
      headers: {
        apikey: cle,
        authorization: 'Bearer ' + cle,
        'content-type': 'application/json'
      },
      body: JSON.stringify({
        email,
        password: randomBytes(24).toString('hex'),
        email_confirm: true,
        user_metadata: { discipolat_import: '1' }
      })
    });
    if (rep.status === 422 || rep.status === 409) { deja++; continue; }
    if (!rep.ok) {
      throw new Error('Création du compte refusée pour ' + (d.id || 'un disciple') + ' (' + rep.status + ').');
    }
    crees++;
  }
  return { crees, deja };
}

async function main() {
  const compter = process.argv.includes('--compter');
  const urlEnv = process.env.SUPABASE_URL || '';
  if (urlEnv.includes('ituvmqlwvypsbkbmeyfg')) {
    throw new Error('Ce projet Supabase n\'est pas celui de Discipolat. Choisissez le projet de l\'application.');
  }
  let onglets;
  if (process.env.SHEET_CSV_DIR) onglets = await lireCsvDir(process.env.SHEET_CSV_DIR);
  else if (process.env.SHEET_ID) onglets = await lireClasseur(process.env.SHEET_ID);
  else throw new Error('Posez SHEET_ID, ou SHEET_CSV_DIR si le classeur n\'est pas public.');

  const data = payloadDepuisOnglets(onglets);
  const comptes = {};
  for (const nom of ONGLETS) comptes[nom] = (onglets[nom] || []).length;
  console.log(JSON.stringify({ lus: comptes }));
  if (compter) return;

  const url = exiger('SUPABASE_URL');
  const cle = exiger('SUPABASE_SERVICE_ROLE');
  if (url.includes('ituvmqlwvypsbkbmeyfg')) {
    throw new Error('Ce projet Supabase n\'est pas celui de Discipolat. Choisissez le projet de l\'application.');
  }
  await verifierSchema(url, cle);
  const auth = await creerComptes(url, cle, data.disciples);
  const rep = await appel(url.replace(/\/$/, '') + '/rest/v1/rpc/importer_feuille', {
    method: 'POST',
    headers: {
      apikey: cle,
      authorization: 'Bearer ' + cle,
      'content-type': 'application/json'
    },
    body: JSON.stringify({ p: data })
  });
  const corps = await rep.text();
  if (!rep.ok) {
    throw new Error('Import refusé (' + rep.status + '). ' + rediger(corps, cle).slice(0, 180));
  }
  const recu = JSON.parse(corps);
  const ecrits = {};
  for (const nom of ['disciples', 'suivi', 'presences', 'programmes', 'parametres', 'reglages', 'secrets', 'absences', 'historique_statuts', 'corrections']) {
    ecrits[nom] = Number(recu[nom]) || 0;
  }
  console.log(JSON.stringify({ comptes: { crees: auth.crees, deja: auth.deja }, ecrits }));
}

const lance = process.argv[1] && process.argv[1].endsWith('importer-feuille.mjs');
if (lance) {
  main().catch((e) => {
    console.error(rediger(e && e.message ? e.message : 'Import impossible.', process.env.SUPABASE_SERVICE_ROLE || ''));
    process.exit(e && e.code === 'SHEET_PRIVE' ? 2 : 1);
  });
}
