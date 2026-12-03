-- Discipolat : Google Sheets -> Postgres (Supabase)
--
-- Onglets du classeur, et colonnes correspondantes.
-- La colonne Jeton n'est pas reprise : la session est celle de Supabase Auth
-- (auth.uid()). Le code à 4 chiffres reste un hash (pin_hash + pin_salt),
-- vérifié ici. Le mot de passe Auth n'est qu'un secret de session, tournant
-- à chaque connexion, jamais le code lui-même.
--
--   Disciples            disciples
--     Id                 id
--     Prenom Nom         prenom nom
--     Telephone          telephone
--     Statut             statut
--     DateInscription    date_inscription
--     DateValidation     date_validation
--     FinEssai           fin_essai
--     DateConfirmation   date_confirmation
--     DateDernierStatut  date_dernier_statut
--     PinHash PinSalt    pin_hash pin_salt
--     (Jeton)            supprimée
--     NoteSuperviseur    note_superviseur
--     Eglise Baptise     eglise baptise
--     Formations         formations
--     FamilleImpact      famille_impact
--     FamilleDisciples   famille_disciples
--     Star               star
--     —                  user_id        (compte Auth du disciple)
--     —                  revoque_avant  (jetons émis avant cette heure sont refusés)
--   Suivi                suivi
--     Cle Semaine        cle semaine
--     DiscipleId Prenom  disciple_id prenom
--     colonnes de cases  cases (jsonb : commande_matin_Lun, enseignements_1, …)
--     Score DetailScore  score detail_score
--     Validation         validation
--     DateValidation     date_validation
--     CommentaireSuperviseur commentaire_superviseur
--     DerniereMaj        derniere_maj
--     Cloture            cloture
--     AutresEnseignements autres_enseignements
--     AutresProgrammes   autres_programmes
--     —                  user_id
--   Presences            presences (mêmes noms, plus user_id)
--   Programmes           programmes
--   Parametres           parametres
--   Reglages             reglages (seuils uniquement ; les secrets sont dans private)
--   Absences             absences
--   Historique_Statuts   historique_statuts (id technique en plus de la ligne du classeur)
--   Corrections          corrections (id technique)
--
-- Fuseau des semaines et de la clôture du dimanche 20 h : Africa/Douala
-- (Cameroun, pas d'heure d'été). L'ancien script utilisait le fuseau du
-- projet Apps Script.

create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;

create schema if not exists private;

do $$
begin
  if to_regclass('auth.users') is null then
    raise exception 'auth.users est introuvable. Exécutez ce script dans l''éditeur SQL Supabase.';
  end if;
  if not exists (select 1 from pg_roles where rolname = 'anon') then
    create role anon nologin;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then
    create role authenticated nologin;
  end if;
end $$;

grant usage on schema public to anon, authenticated;

-- ---------------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------------

create table public.disciples (
  id text primary key,
  user_id uuid not null unique references auth.users (id) on delete cascade,
  prenom text not null,
  nom text not null,
  telephone text not null,
  statut text not null,
  date_inscription timestamptz not null default now(),
  date_validation timestamptz,
  fin_essai date,
  date_confirmation timestamptz,
  date_dernier_statut timestamptz not null default now(),
  pin_hash text not null,
  pin_salt text not null,
  note_superviseur text not null default '',
  eglise text not null default '',
  baptise text not null default '',
  formations text not null default '',
  famille_impact text not null default '',
  famille_disciples text not null default '',
  star text not null default '',
  revoque_avant timestamptz,
  constraint disciples_statut_chk check (statut in (
    'Candidat', 'Période d''essai', 'Disciple actif', 'En observation',
    'Zone critique', 'Retiré', 'Non retenu'
  ))
);

create table public.suivi (
  cle text primary key,
  semaine date not null,
  disciple_id text not null references public.disciples (id) on delete cascade,
  user_id uuid not null default auth.uid(),
  prenom text not null default '',
  score integer not null default 0,
  detail_score text not null default '',
  validation text not null default 'À valider',
  date_validation timestamptz,
  commentaire_superviseur text not null default '',
  derniere_maj timestamptz not null default now(),
  cloture boolean not null default false,
  autres_enseignements text not null default '',
  autres_programmes text not null default '',
  cases jsonb not null default '{}'::jsonb,
  constraint suivi_validation_chk check (validation in ('À valider', 'Validé', 'Corrigé'))
);

create table public.presences (
  cle text primary key,
  semaine date not null,
  disciple_id text not null references public.disciples (id) on delete cascade,
  user_id uuid not null default auth.uid(),
  prenom text not null default '',
  programme_id text not null,
  present boolean not null default false,
  al_heure boolean not null default false,
  derniere_maj timestamptz not null default now()
);

create table public.programmes (
  id text primary key,
  nom text not null,
  type text not null,
  horaire text not null default '',
  date_prog date,
  semaine date,
  actif boolean not null default true,
  ordre integer not null default 99,
  eglise text not null default '',
  constraint programmes_type_chk check (type in ('fixe', 'optionnel'))
);

create table public.parametres (
  id text primary key,
  libelle text not null,
  type text not null,
  elements text not null default '',
  jours_prevus text not null default '',
  poids numeric not null default 1,
  actif boolean not null default true,
  ordre integer not null default 99,
  constraint parametres_type_chk check (type in ('jour', 'semaine', 'programmes', 'ponctualite'))
);

create table public.reglages (
  cle text primary key,
  valeur text not null
);

create table public.absences (
  id text primary key,
  date_demande timestamptz not null default now(),
  disciple_id text not null references public.disciples (id) on delete cascade,
  user_id uuid not null default auth.uid(),
  prenom text not null default '',
  semaine date not null,
  critere text not null,
  element text not null,
  libelle text not null default '',
  motif text not null,
  precision_motif text not null default '',
  etat text not null,
  date_decision timestamptz,
  constraint absences_etat_chk check (etat in ('En attente', 'Acceptée', 'Refusée', 'Annulée')),
  constraint absences_motif_chk check (motif in ('Maladie', 'Travail', 'Voyage', 'Autre'))
);

create table public.historique_statuts (
  id bigint generated always as identity primary key,
  horodatage timestamptz not null default now(),
  disciple_id text not null references public.disciples (id) on delete cascade,
  user_id uuid,
  prenom text not null default '',
  ancien_statut text not null default '',
  nouveau_statut text not null,
  origine text not null,
  motif text not null default ''
);

create table public.corrections (
  id bigint generated always as identity primary key,
  horodatage timestamptz not null default now(),
  disciple_id text not null references public.disciples (id) on delete cascade,
  user_id uuid,
  semaine date not null,
  critere text not null,
  ancienne_valeur text not null,
  nouvelle_valeur text not null
);

create index suivi_disciple_idx on public.suivi (disciple_id, semaine);
create index presences_disciple_idx on public.presences (disciple_id, semaine);
create index absences_disciple_idx on public.absences (disciple_id, semaine);
create index historique_disciple_idx on public.historique_statuts (disciple_id, horodatage);

-- Secrets (code superviseur, clé de l'adresse réservée) : hors API.
create table private.secrets (
  cle text primary key,
  valeur text not null
);

create table private.superviseurs (
  user_id uuid primary key references auth.users (id) on delete cascade,
  revoque_avant timestamptz
);

create table private.tentatives (
  cle text primary key,
  echecs integer not null default 0,
  echecs_long integer not null default 0,
  maj_court timestamptz not null default now(),
  maj_long timestamptz not null default now()
);

create table private.inscriptions (
  email text primary key,
  nonce text not null,
  pin_hash text not null,
  pin_salt text not null,
  prenom text not null,
  nom text not null,
  telephone text not null,
  fiche jsonb not null,
  expire timestamptz not null
);

create table private.nonces_superviseur (
  nonce text primary key,
  expire timestamptz not null
);

insert into public.parametres (id, libelle, type, elements, jours_prevus, poids, actif, ordre) values
  ('commande_matin', 'Commande au matin', 'jour', '', 'Lun,Mar,Mer,Jeu,Ven', 1, true, 1),
  ('bible', 'Lecture-méditation de la Bible (30 min)', 'jour', '', 'Lun,Mar,Mer,Jeu,Ven,Sam,Dim', 1, true, 2),
  ('priere', 'Prière personnelle', 'jour', '', 'Lun,Mar,Mer,Jeu,Ven,Sam,Dim', 1, true, 3),
  ('enseignements', 'Enseignements des apôtres', 'semaine', 'Enseignement apôtre Yves;Enseignement apôtre Yvan', '', 1, true, 4),
  ('jeune', 'Jeûne d''un jour', 'semaine', 'Jeûne d''un jour dans la semaine', '', 1, true, 5),
  ('programmes', 'Programmes de l''église', 'programmes', '', '', 1, true, 6),
  ('ponctualite', 'Ponctualité', 'ponctualite', '', '', 1, true, 7);

insert into public.programmes (id, nom, type, horaire, actif, ordre, eglise) values
  ('etude_biblique', 'Étude biblique', 'fixe', 'Mercredi 18h00', true, 1, 'ICC Centre-Ville'),
  ('adp', 'ADP', 'fixe', 'Vendredi 18h00', true, 2, 'ICC Centre-Ville'),
  ('culte_1', 'Culte 1', 'fixe', 'Dimanche 08h00', true, 3, 'ICC Centre-Ville'),
  ('culte_2', 'Culte 2', 'fixe', 'Dimanche 11h00', true, 4, 'ICC Centre-Ville');

insert into public.reglages (cle, valeur) values
  ('SeuilActif', '75'),
  ('SeuilCritique', '50'),
  ('SemainesEssai', '4'),
  ('SemainesZone', '2');

-- ---------------------------------------------------------------------------
-- Petits outils
-- ---------------------------------------------------------------------------

create or replace function private.autoriser() returns void
language plpgsql as $$
begin
  perform set_config('discipolat.via_appel', 'on', true);
end $$;

create or replace function private.via_appel() returns boolean
language sql stable as $$
  select current_setting('discipolat.via_appel', true) = 'on'
$$;

create or replace function private.local_ts() returns timestamp
language sql stable as $$
  select now() at time zone 'Africa/Douala'
$$;

create or replace function private.fmt_date(p timestamptz) returns text
language sql stable as $$
  select case when p is null then '' else to_char(p at time zone 'Africa/Douala', 'DD/MM/YYYY HH24:MI') end
$$;

create or replace function private.semaine_id(p_decalage integer) returns date
language sql stable as $$
  select (private.local_ts()::date - (extract(isodow from private.local_ts())::int - 1))
       + coalesce(p_decalage, 0) * 7
$$;

create or replace function private.semaine_libelle(p date) returns text
language sql immutable as $$
  select 'Semaine du ' || to_char(p, 'DD/MM') || ' au ' || to_char(p + 6, 'DD/MM')
$$;

create or replace function private.semaine_cloturee(p date) returns boolean
language plpgsql stable as $$
declare
  actuelle date := private.semaine_id(0);
begin
  if p < actuelle then return true; end if;
  if p > actuelle then return false; end if;
  return extract(isodow from private.local_ts()) = 7 and extract(hour from private.local_ts()) >= 20;
end $$;

create or replace function private.jour_courant() returns integer
language sql stable as $$
  select extract(isodow from private.local_ts())::int - 1
$$;

create or replace function private.slugifier(p text) returns text
language plpgsql immutable as $$
declare
  s text := lower(coalesce(p, ''));
begin
  s := translate(s,
    'àáâãäåèéêëìíîïòóôõöùúûüýÿçñ',
    'aaaaaaeeeeiiiiooooouuuuyycn');
  s := regexp_replace(s, '[^a-z0-9]+', '-', 'g');
  s := trim(both '-' from s);
  if s = '' then s := 'disciple'; end if;
  return left(s, 40);
end $$;

create or replace function private.hacher_pin(p_pin text, p_salt text) returns text
language sql immutable as $$
  select encode(extensions.digest(convert_to(coalesce(p_salt, '') || coalesce(p_pin, ''), 'UTF8'), 'sha256'), 'hex')
$$;

create or replace function private.verifier_pin(p_pin text, p_salt text, p_hash text) returns boolean
language sql immutable as $$
  select coalesce(p_hash, '') <> '' and (
    private.hacher_pin(p_pin, p_salt) = lower(p_hash)
    or encode(extensions.digest(convert_to(coalesce(p_pin, '') || coalesce(p_salt, ''), 'UTF8'), 'sha256'), 'hex') = lower(p_hash)
  )
$$;

create or replace function private.chiffres(p text) returns text
language sql immutable as $$
  select regexp_replace(coalesce(p, ''), '\D', '', 'g')
$$;

create or replace function private.telephone_cm(p text) returns text
language plpgsql immutable as $$
declare
  c text := private.chiffres(p);
begin
  if length(c) = 14 and left(c, 5) = '00237' then c := substr(c, 6); end if;
  if length(c) = 12 and left(c, 3) = '237' then c := substr(c, 4); end if;
  if c ~ '^6[0-9]{8}$' then return c; end if;
  return '';
end $$;

create or replace function private.formater_tel(p text) returns text
language sql immutable as $$
  select substr(p, 1, 1) || ' ' || substr(p, 2, 2) || ' ' || substr(p, 4, 2) || ' ' || substr(p, 6, 2) || ' ' || substr(p, 8, 2)
$$;

create or replace function private.cle_tel(p text) returns text
language sql immutable as $$
  select right(private.chiffres(p), 9)
$$;

create unique index disciples_tel_actif_idx
  on public.disciples (private.cle_tel(telephone))
  where statut <> 'Non retenu';

create or replace function private.email_disciple(p_tel text) returns text
language sql immutable as $$
  select 'd' || p_tel || '@auth.discipolat.invalid'
$$;

create or replace function private.email_superviseur() returns text
language sql immutable as $$
  select 'superviseur@auth.discipolat.invalid'
$$;

create or replace function private.est_vrai_json(p jsonb) returns boolean
language sql immutable as $$
  select case
    when p is null then false
    when jsonb_typeof(p) = 'boolean' then p::text::boolean
    when jsonb_typeof(p) = 'string' then lower(p #>> '{}') in ('true', '1', 'oui')
    else false
  end
$$;

create or replace function private.case_vraie(p_cases jsonb, p_cle text) returns boolean
language sql immutable as $$
  select private.est_vrai_json(coalesce(p_cases, '{}'::jsonb) -> p_cle)
$$;

create or replace function public.est_admin() returns boolean
language plpgsql stable security definer set search_path = private, public as $$
begin
  return exists (select 1 from private.superviseurs where user_id = auth.uid());
end $$;

create or replace function private.verifier_revocation(p_revoque timestamptz) returns void
language plpgsql stable as $$
declare
  iat bigint;
begin
  if p_revoque is null then return; end if;
  iat := nullif(auth.jwt() ->> 'iat', '')::bigint;
  if iat is null or iat < floor(extract(epoch from p_revoque))::bigint then
    raise exception 'Session expirée. Déconnectez-vous puis reconnectez-vous.';
  end if;
end $$;

create or replace function private.reglages()
returns table (seuil_actif integer, seuil_critique integer, semaines_essai integer, semaines_zone integer)
language sql stable as $$
  select
    coalesce((select valeur::int from public.reglages where cle = 'SeuilActif'), 75),
    coalesce((select valeur::int from public.reglages where cle = 'SeuilCritique'), 50),
    coalesce((select valeur::int from public.reglages where cle = 'SemainesEssai'), 4),
    coalesce((select valeur::int from public.reglages where cle = 'SemainesZone'), 2)
$$;

create or replace function private.secret(p_cle text) returns text
language sql stable security definer set search_path = private as $$
  select valeur from private.secrets where cle = p_cle
$$;

create or replace function private.ecrire_secret(p_cle text, p_valeur text) returns void
language plpgsql security definer set search_path = private as $$
begin
  insert into private.secrets (cle, valeur) values (p_cle, p_valeur)
  on conflict (cle) do update set valeur = excluded.valeur;
end $$;

create or replace function private.eglise_defaut() returns text
language sql immutable as $$ select 'ICC Centre-Ville' $$;

create or replace function private.eglises_base() returns text[]
language sql immutable as $$
  select array[
    'ICC Yaoundé - Eglise Principale', 'ICC Odza Borne 10', 'ICC Biyem-Assi', 'ICC Soa', 'ICC Oyom-Abang', 'ICC Bafoussam',
    'ICC Sangmelima', 'ICC Nsam', 'ICC Mbalngong', 'ICC Centre-Ville', 'ICC Nkoabang', 'ICC Dschang', 'ICC Bandjoun', 'ICC Ebolowa',
    'ICC Mbalmayo', 'ICC Garoua', 'ICC Obala', 'ICC Mbankomo', 'ICC Foulassi', 'ICC Obobogo', 'ICC Okola'
  ]
$$;

create or replace function private.jours() returns text[]
language sql immutable as $$
  select array['Lun','Mar','Mer','Jeu','Ven','Sam','Dim']
$$;

create or replace function private.jours_longs() returns text[]
language sql immutable as $$
  select array['Lundi','Mardi','Mercredi','Jeudi','Vendredi','Samedi','Dimanche']
$$;

create or replace function private.eglise_de(p public.disciples) returns text
language sql immutable as $$
  select coalesce(nullif(btrim(p.eglise), ''), private.eglise_defaut())
$$;

create or replace function private.nom_affiche(p public.disciples) returns text
language sql immutable as $$
  select btrim(coalesce(p.prenom, '') || ' ' || coalesce(p.nom, ''))
$$;

create or replace function private.fiche_complete(p public.disciples) returns boolean
language sql immutable as $$
  select btrim(p.eglise) <> '' and btrim(p.baptise) <> '' and btrim(p.formations) <> ''
     and btrim(p.star) <> '' and btrim(p.famille_impact) <> '' and btrim(p.famille_disciples) <> ''
$$;

create or replace function private.fiche_de(p public.disciples) returns jsonb
language sql immutable as $$
  select jsonb_build_object(
    'eglise', p.eglise, 'baptise', p.baptise, 'formations', p.formations,
    'star', p.star, 'familleImpact', p.famille_impact, 'familleDisciples', p.famille_disciples
  )
$$;

-- Critères actifs ou tous. elements et jours sont des tableaux.
create or replace function private.lire_criteres(p_actifs boolean)
returns table (
  id text, libelle text, type text, elements text[], jours_prevus text[],
  poids numeric, actif boolean, ordre integer
)
language sql stable as $$
  select c.id, c.libelle, c.type,
    coalesce((select array_agg(x) from (
      select btrim(v) as x from unnest(string_to_array(c.elements, ';')) v where btrim(v) <> ''
    ) s), array[]::text[]),
    case
      when cardinality(coalesce((select array_agg(j) from unnest(private.jours()) j
            where j = any (string_to_array(replace(c.jours_prevus, ' ', ''), ','))), array[]::text[])) > 0
      then (select array_agg(j) from unnest(private.jours()) j
            where j = any (string_to_array(replace(c.jours_prevus, ' ', ''), ',')))
      else private.jours()
    end,
    c.poids, c.actif, c.ordre
  from public.parametres c
  where p_actifs is not true or c.actif
  order by c.ordre, c.id
$$;

create or replace function private.jour_programme(p_date date, p_horaire text) returns integer
language plpgsql immutable as $$
declare
  mot text;
  i integer;
begin
  if p_date is not null then
    return extract(isodow from p_date)::int - 1;
  end if;
  mot := lower(split_part(btrim(coalesce(p_horaire, '')), ' ', 1));
  i := array_position(array['lundi','mardi','mercredi','jeudi','vendredi','samedi','dimanche'], mot);
  if i is null then return 6; end if;
  return i - 1;
end $$;

create or replace function private.eglise_programme(p_eglise text, p_type text) returns text
language sql immutable as $$
  select case
    when btrim(coalesce(p_eglise, '')) <> '' then btrim(p_eglise)
    when p_type = 'fixe' then private.eglise_defaut()
    else ''
  end
$$;

-- Blocage des codes faux : 5 essais / 10 min, 15 essais / 6 h.
create or replace function private.verifier_blocage(p_cle text) returns void
language plpgsql security definer set search_path = private as $$
declare
  t private.tentatives;
  court integer := 0;
  lng integer := 0;
begin
  select * into t from private.tentatives where cle = p_cle for update;
  if not found then return; end if;
  if t.maj_long >= now() - interval '6 hours' then lng := t.echecs_long; end if;
  if t.maj_court >= now() - interval '10 minutes' then court := t.echecs; end if;
  if lng >= 15 then
    if p_cle = 'admin' then
      raise exception 'Trop de codes faux : l''espace superviseur est bloqué pendant 6 heures.';
    end if;
    raise exception 'Trop de codes faux : ce compte est bloqué pendant 6 heures. Le superviseur peut le débloquer en réinitialisant votre code.';
  end if;
  if court >= 5 then
    raise exception 'Trop d''essais. Réessayez dans 10 minutes.';
  end if;
end $$;

create or replace function private.enregistrer_echec(p_cle text) returns void
language plpgsql security definer set search_path = private as $$
declare
  t private.tentatives;
begin
  select * into t from private.tentatives where cle = p_cle for update;
  if not found then
    insert into private.tentatives (cle, echecs, echecs_long) values (p_cle, 1, 1);
    return;
  end if;
  if t.maj_court < now() - interval '10 minutes' then t.echecs := 0; end if;
  if t.maj_long < now() - interval '6 hours' then t.echecs_long := 0; end if;
  update private.tentatives
     set echecs = t.echecs + 1, echecs_long = t.echecs_long + 1,
         maj_court = now(), maj_long = now()
   where cle = p_cle;
end $$;

create or replace function private.effacer_echecs(p_cle text) returns void
language sql security definer set search_path = private as $$
  delete from private.tentatives where cle = p_cle
$$;

create or replace function private.nouveau_secret(p_user uuid) returns text
language plpgsql security definer set search_path = public, extensions, auth as $$
declare
  secret text := encode(extensions.gen_random_bytes(24), 'hex');
begin
  update auth.users
     set encrypted_password = extensions.crypt(secret, extensions.gen_salt('bf', 10)),
         updated_at = now()
   where id = p_user;
  if not found then
    raise exception 'Compte de connexion introuvable.';
  end if;
  return secret;
end $$;

create or replace function private.couper_sessions(p_user uuid) returns void
language plpgsql security definer set search_path = auth as $$
begin
  begin
    execute 'delete from auth.refresh_tokens where user_id = $1' using p_user;
  exception when undefined_table then null;
  end;
  begin
    execute 'delete from auth.sessions where user_id = $1' using p_user;
  exception when undefined_table then null;
  end;
end $$;

-- ---------------------------------------------------------------------------
-- Inscription : le trigger ne touche que les adresses techniques Discipolat.
-- Les autres comptes du projet Supabase ne sont pas modifiés.
-- ---------------------------------------------------------------------------

create or replace function private.avant_compte() returns trigger
language plpgsql security definer set search_path = private, public as $$
declare
  pend private.inscriptions;
begin
  if new.email is null or new.email not like '%@auth.discipolat.invalid' then
    return new;
  end if;
  new.email_confirmed_at := coalesce(new.email_confirmed_at, now());
  if new.email = private.email_superviseur() then
    if not exists (
      select 1 from private.nonces_superviseur
      where nonce = coalesce(new.raw_user_meta_data ->> 'nonce', '') and expire > now()
    ) then
      raise exception 'Espace réservé au superviseur.';
    end if;
    return new;
  end if;
  select * into pend from private.inscriptions
   where email = new.email and expire > now();
  if not found or pend.nonce is distinct from coalesce(new.raw_user_meta_data ->> 'nonce', '') then
    raise exception 'Inscription incomplète. Recommencez depuis le formulaire.';
  end if;
  return new;
end $$;

create or replace function private.apres_compte() returns trigger
language plpgsql security definer set search_path = private, public, extensions as $$
declare
  pend private.inscriptions;
  champs jsonb;
  tel text;
  slug text;
  n integer;
  prog jsonb;
  i integer;
begin
  if new.email is null or new.email not like '%@auth.discipolat.invalid' then
    return new;
  end if;
  perform private.autoriser();
  if new.email = private.email_superviseur() then
    insert into private.superviseurs (user_id) values (new.id) on conflict do nothing;
    delete from private.nonces_superviseur where nonce = coalesce(new.raw_user_meta_data ->> 'nonce', '');
  else
    select * into pend from private.inscriptions where email = new.email;
    if not found then
      raise exception 'Inscription incomplète. Recommencez depuis le formulaire.';
    end if;
    champs := pend.fiche;
    tel := pend.telephone;
    if exists (
      select 1 from public.disciples
      where private.cle_tel(telephone) = private.cle_tel(tel) and statut <> 'Non retenu'
    ) then
      raise exception 'Ce numéro a déjà un compte. Connectez-vous avec votre numéro et votre code.';
    end if;
    slug := private.slugifier(pend.prenom || '-' || pend.nom);
    n := 2;
    while exists (select 1 from public.disciples where id = slug) or slug = 'admin' loop
      slug := private.slugifier(pend.prenom || '-' || pend.nom) || '-' || n;
      n := n + 1;
    end loop;
    insert into public.disciples (
      id, user_id, prenom, nom, telephone, statut, date_inscription, date_dernier_statut,
      pin_hash, pin_salt, eglise, baptise, formations, star, famille_impact, famille_disciples
    ) values (
      slug, new.id, pend.prenom, pend.nom, tel, 'Candidat', now(), now(),
      pend.pin_hash, pend.pin_salt,
      champs ->> 'Eglise', champs ->> 'Baptise', champs ->> 'Formations', champs ->> 'Star',
      champs ->> 'FamilleImpact', champs ->> 'FamilleDisciples'
    );
    insert into public.historique_statuts (disciple_id, user_id, prenom, ancien_statut, nouveau_statut, origine, motif)
    values (slug, new.id, pend.prenom, '', 'Candidat', 'Disciple', 'Inscription');
    perform private.assurer_programmes(champs ->> 'Eglise', champs -> 'programmes');
    delete from private.inscriptions where email = new.email;
  end if;
  update auth.users
     set raw_user_meta_data = coalesce(raw_user_meta_data, '{}'::jsonb) - 'nonce'
   where id = new.id;
  return new;
end $$;

drop trigger if exists discipolat_avant_compte on auth.users;
create trigger discipolat_avant_compte
  before insert on auth.users
  for each row execute function private.avant_compte();

drop trigger if exists discipolat_apres_compte on auth.users;
create trigger discipolat_apres_compte
  after insert on auth.users
  for each row execute function private.apres_compte();

-- La fonction assurer_programmes est créée plus bas ; le trigger ne s'exécute
-- qu'à l'insertion, donc l'ordre de création dans ce fichier suffit
-- tant que la fonction existe avant la première inscription.

-- ---------------------------------------------------------------------------
-- Fiche, programmes
-- ---------------------------------------------------------------------------

create or replace function private.nettoyer_programmes(p jsonb) returns jsonb
language plpgsql immutable as $$
declare
  item jsonb;
  nom text;
  jour text;
  m text[];
  heure text;
  out jsonb := '[]'::jsonb;
  n integer := 0;
begin
  if p is null or jsonb_typeof(p) <> 'array' then return out; end if;
  for item in select value from jsonb_array_elements(p) loop
    n := n + 1;
    if n > 12 then exit; end if;
    nom := left(btrim(coalesce(item ->> 'nom', '')), 40);
    if length(nom) < 2 then
      raise exception 'Donnez un nom à chaque programme (ex. : Culte 1).';
    end if;
    jour := coalesce(item ->> 'jour', '');
    if array_position(private.jours_longs(), jour) is null then
      raise exception 'Choisissez le jour du programme « % ».', nom;
    end if;
    m := regexp_match(btrim(coalesce(item ->> 'heure', '')), '^(\d{1,2})\s*[:hH]\s*(\d{2})?$');
    if m is null or m[1]::int > 23 or coalesce(m[2], '0')::int > 59 then
      raise exception 'Indiquez l''heure du programme « % » (ex. : 08:00).', nom;
    end if;
    heure := lpad(m[1]::int::text, 2, '0') || 'h' || coalesce(m[2], '00');
    out := out || jsonb_build_array(jsonb_build_object('nom', nom, 'horaire', jour || ' ' || heure));
  end loop;
  return out;
end $$;

create or replace function private.nettoyer_fiche(p jsonb) returns jsonb
language plpgsql immutable as $$
declare
  f jsonb := coalesce(p, '{}'::jsonb);
  eglise text := left(btrim(coalesce(f ->> 'eglise', '')), 60);
  baptise text := btrim(coalesce(f ->> 'baptise', ''));
  formations jsonb := coalesce(f -> 'formations', '[]'::jsonb);
  gardes text[] := array[]::text[];
  x text;
  impact text := left(btrim(coalesce(f ->> 'familleImpact', '')), 60);
  disciples text := left(btrim(coalesce(f ->> 'familleDisciples', '')), 60);
  star text := left(btrim(coalesce(f ->> 'star', '')), 300);
  progs jsonb;
begin
  if length(eglise) < 2 then raise exception 'Choisissez votre église.'; end if;
  if baptise not in ('Oui', 'Non') then raise exception 'Indiquez si vous êtes baptisé(e).'; end if;
  if jsonb_typeof(formations) = 'array' then
    for x in select value #>> '{}' from jsonb_array_elements(formations) loop
      if x = any (array['Formation 001', 'Formation 101', 'Formation 201']) then
        gardes := gardes || x;
      end if;
    end loop;
  end if;
  if length(impact) < 2 then raise exception 'Indiquez votre famille d''impact (ou « Non »).'; end if;
  if length(disciples) < 2 then raise exception 'Indiquez votre famille de disciples (ou « Non »).'; end if;
  if length(star) < 2 then raise exception 'Indiquez si vous êtes STAR et vos départements (ou « Non »).'; end if;
  progs := private.nettoyer_programmes(f -> 'programmes');
  return jsonb_build_object(
    'Eglise', eglise, 'Baptise', baptise,
    'Formations', case when cardinality(gardes) = 0 then 'Aucune' else array_to_string(gardes, ', ') end,
    'Star', star, 'FamilleImpact', impact, 'FamilleDisciples', disciples,
    'programmes', progs
  );
end $$;

create or replace function private.programmes_eglise(p_eglise text) returns jsonb
language sql stable as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'nom', nom, 'horaire', horaire) order by ordre, id), '[]'::jsonb)
  from public.programmes
  where id is not null and actif and type = 'fixe'
    and private.eglise_programme(eglise, type) = p_eglise
$$;

create or replace function private.creer_programmes_eglise(p_eglise text, p_liste jsonb) returns void
language plpgsql security definer set search_path = public, private as $$
declare
  item jsonb;
  base text;
  pid text;
  n integer;
  ordre integer;
begin
  perform private.autoriser();
  select count(*) into ordre from public.programmes
   where actif and type = 'fixe' and private.eglise_programme(eglise, type) = p_eglise;
  for item in select value from jsonb_array_elements(coalesce(p_liste, '[]'::jsonb)) loop
    base := left(replace(private.slugifier(regexp_replace(p_eglise, '^ICC\s+', '', 'i')), '-', '_'), 16)
         || '_' || left(replace(private.slugifier(item ->> 'nom'), '-', '_'), 16);
    pid := base;
    n := 2;
    while exists (select 1 from public.programmes where id = pid) loop
      pid := base || '_' || n;
      n := n + 1;
    end loop;
    ordre := ordre + 1;
    insert into public.programmes (id, nom, type, horaire, actif, ordre, eglise)
    values (pid, item ->> 'nom', 'fixe', item ->> 'horaire', true, ordre, p_eglise);
  end loop;
end $$;

create or replace function private.assurer_programmes(p_eglise text, p_liste jsonb) returns void
language plpgsql as $$
begin
  if jsonb_array_length(private.programmes_eglise(p_eglise)) > 0 then return; end if;
  if p_liste is null or jsonb_array_length(p_liste) = 0 then
    raise exception 'Indiquez au moins un programme de votre église (ex. : Culte, dimanche 08:00).';
  end if;
  perform private.creer_programmes_eglise(p_eglise, p_liste);
end $$;

create or replace function private.programmes_semaine(p_semaine date, p_eglise text) returns jsonb
language sql stable as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', id, 'nom', nom, 'type', type, 'horaire', horaire,
    'date', case when date_prog is null then '' else to_char(date_prog, 'DD/MM/YYYY') end,
    'ordre', ordre,
    'jour', private.jour_programme(date_prog, horaire)
  ) order by case when type = 'fixe' then 0 else 1 end, ordre, id), '[]'::jsonb)
  from public.programmes
  where actif and (
    (type = 'fixe' and private.eglise_programme(eglise, type) = p_eglise)
    or (type <> 'fixe' and semaine = p_semaine and (private.eglise_programme(eglise, type) = '' or private.eglise_programme(eglise, type) = p_eglise))
  )
$$;

create or replace function private.absences_map(p_disciple text, p_semaine date) returns jsonb
language plpgsql stable as $$
declare
  a record;
  m jsonb := '{}'::jsonb;
  k text;
begin
  for a in
    select * from public.absences
    where disciple_id = p_disciple and semaine = p_semaine
    order by date_demande, id
  loop
    k := a.critere || ':' || a.element;
    if a.etat = 'Annulée' then
      m := m - k;
    else
      m := m || jsonb_build_object(k, jsonb_build_object(
        'id', a.id, 'motif', a.motif, 'precision', a.precision_motif, 'etat', a.etat
      ));
    end if;
  end loop;
  return m;
end $$;

create or replace function private.excuse(p_map jsonb, p_critere text, p_element text) returns boolean
language sql immutable as $$
  select coalesce(p_map -> (p_critere || ':' || p_element) ->> 'etat', '') = 'Acceptée'
$$;

create or replace function private.presences_map(p_disciple text, p_semaine date) returns jsonb
language sql stable as $$
  select coalesce(jsonb_object_agg(programme_id, jsonb_build_object('present', present, 'alHeure', al_heure)), '{}'::jsonb)
  from public.presences
  where disciple_id = p_disciple and semaine = p_semaine
$$;

-- ---------------------------------------------------------------------------
-- Score
-- ---------------------------------------------------------------------------

create or replace function private.calculer_score(
  p_cases jsonb, p_presences jsonb, p_absences jsonb, p_programmes jsonb,
  p_en_cours boolean, p_jour integer
) returns jsonb
language plpgsql stable as $$
declare
  c record;
  fait integer;
  attendu integer;
  ok boolean;
  j text;
  ji integer;
  el text;
  i integer;
  prog jsonb;
  pr jsonb;
  taux numeric;
  detail jsonb := '[]'::jsonb;
  obtenu numeric := 0;
  total numeric := 0;
  pas boolean;
begin
  for c in select * from private.lire_criteres(true) loop
    fait := 0;
    attendu := 0;
    if c.type = 'jour' then
      ji := 0;
      foreach j in array private.jours() loop
        if j = any (c.jours_prevus) then
          ok := private.case_vraie(p_cases, c.id || '_' || j);
          pas := p_en_cours and ji >= p_jour;
          if ok then
            fait := fait + 1; attendu := attendu + 1;
          elsif not private.excuse(p_absences, c.id, j) and not pas then
            attendu := attendu + 1;
          end if;
        end if;
        ji := ji + 1;
      end loop;
    elsif c.type = 'semaine' then
      i := 1;
      foreach el in array c.elements loop
        ok := private.case_vraie(p_cases, c.id || '_' || i);
        if ok then
          fait := fait + 1; attendu := attendu + 1;
        elsif not p_en_cours then
          attendu := attendu + 1;
        end if;
        i := i + 1;
      end loop;
    elsif c.type = 'programmes' then
      for prog in select value from jsonb_array_elements(coalesce(p_programmes, '[]'::jsonb)) loop
        pr := p_presences -> (prog ->> 'id');
        pas := p_en_cours and (prog ->> 'jour')::int >= p_jour;
        if coalesce((pr ->> 'present')::boolean, false) then
          fait := fait + 1; attendu := attendu + 1;
        elsif not private.excuse(p_absences, 'programmes', prog ->> 'id') and not pas then
          attendu := attendu + 1;
        end if;
      end loop;
    elsif c.type = 'ponctualite' then
      for prog in select value from jsonb_array_elements(coalesce(p_programmes, '[]'::jsonb)) loop
        pr := p_presences -> (prog ->> 'id');
        if coalesce((pr ->> 'present')::boolean, false) then
          attendu := attendu + 1;
          if coalesce((pr ->> 'alHeure')::boolean, false) then fait := fait + 1; end if;
        end if;
      end loop;
    end if;
    if attendu = 0 then taux := null; else taux := fait::numeric / attendu; end if;
    detail := detail || jsonb_build_array(jsonb_build_object(
      'id', c.id, 'label', c.libelle, 'type', c.type, 'fait', fait, 'attendu', attendu,
      'taux', case when taux is null then null else round(taux * 100)::int end
    ));
    if taux is not null then
      obtenu := obtenu + taux * c.poids;
      total := total + c.poids;
    end if;
  end loop;
  return jsonb_build_object(
    'score', case when total = 0 then 0 else round(obtenu / total * 100)::int end,
    'detail', detail
  );
end $$;

create or replace function private.detail_texte(p_detail jsonb) returns text
language sql immutable as $$
  select coalesce(string_agg(split_part(x ->> 'label', ' (', 1) || ' ' || (x ->> 'fait') || '/' || (x ->> 'attendu'), ' · '), '')
  from jsonb_array_elements(coalesce(p_detail, '[]'::jsonb)) x
  where coalesce((x ->> 'attendu')::int, 0) > 0
$$;

create or replace function private.assurer_suivi(p public.disciples, p_semaine date) returns public.suivi
language plpgsql security definer set search_path = public, private as $$
declare
  s public.suivi;
  cases jsonb := '{}'::jsonb;
  c record;
  j text;
  i integer;
begin
  perform private.autoriser();
  select * into s from public.suivi where cle = to_char(p_semaine, 'YYYY-MM-DD') || '_' || p.id;
  if found then return s; end if;
  for c in select * from private.lire_criteres(true) loop
    if c.type = 'jour' then
      foreach j in array private.jours() loop
        cases := cases || jsonb_build_object(c.id || '_' || j, false);
      end loop;
    elsif c.type = 'semaine' then
      for i in 1..cardinality(c.elements) loop
        cases := cases || jsonb_build_object(c.id || '_' || i, false);
      end loop;
    end if;
  end loop;
  insert into public.suivi (cle, semaine, disciple_id, user_id, prenom, score, validation, derniere_maj, cases)
  values (to_char(p_semaine, 'YYYY-MM-DD') || '_' || p.id, p_semaine, p.id, p.user_id, p.prenom, 0, 'À valider', now(), cases)
  returning * into s;
  return s;
end $$;

create or replace function private.recalculer(p public.disciples, p_semaine date, p_extra jsonb default '{}'::jsonb) returns public.suivi
language plpgsql security definer set search_path = public, private as $$
declare
  s public.suivi;
  en_cours boolean := not private.semaine_cloturee(p_semaine);
  calc jsonb;
begin
  perform private.autoriser();
  s := private.assurer_suivi(p, p_semaine);
  calc := private.calculer_score(
    s.cases,
    private.presences_map(p.id, p_semaine),
    private.absences_map(p.id, p_semaine),
    private.programmes_semaine(p_semaine, private.eglise_de(p)),
    en_cours,
    private.jour_courant()
  );
  update public.suivi set
    score = (calc ->> 'score')::int,
    detail_score = private.detail_texte(calc -> 'detail'),
    derniere_maj = now(),
    cloture = not en_cours,
    validation = coalesce(p_extra ->> 'validation', validation),
    date_validation = case when p_extra ? 'date_validation' then now() else date_validation end,
    commentaire_superviseur = coalesce(p_extra ->> 'commentaire', commentaire_superviseur)
  where cle = s.cle
  returning * into s;
  return s;
end $$;

create or replace function private.cloturer_semaines() returns void
language plpgsql security definer set search_path = public, private as $$
declare
  l record;
  d public.disciples;
begin
  perform private.autoriser();
  for l in
    select * from public.suivi
    where cloture is not true and private.semaine_cloturee(semaine)
  loop
    select * into d from public.disciples where id = l.disciple_id;
    if found then
      perform private.recalculer(d, l.semaine, '{}'::jsonb);
    end if;
  end loop;
end $$;

create or replace function private.serie_jours(p_disciple text, p_critere_id text) returns integer
language plpgsql stable as $$
declare
  c record;
  serie integer := 0;
  o integer;
  s date;
  ligne public.suivi;
  amap jsonb;
  j integer;
  jour text;
  auj integer := private.jour_courant();
begin
  select * into c from private.lire_criteres(true) where id = p_critere_id;
  if not found then return 0; end if;
  for o in 0..25 loop
    s := private.semaine_id(-o);
    select * into ligne from public.suivi where disciple_id = p_disciple and semaine = s;
    amap := private.absences_map(p_disciple, s);
    for j in reverse 6..0 loop
      if o = 0 and j > auj then continue; end if;
      jour := (private.jours())[j + 1];
      if not (jour = any (c.jours_prevus)) then continue; end if;
      if private.case_vraie(coalesce(ligne.cases, '{}'::jsonb), c.id || '_' || jour) then
        serie := serie + 1;
        continue;
      end if;
      if o = 0 and j = auj then continue; end if;
      if private.excuse(amap, c.id, jour) then continue; end if;
      return serie;
    end loop;
  end loop;
  return serie;
end $$;

create or replace function private.semaines_essai(p public.disciples) returns date[]
language plpgsql stable as $$
declare
  n integer;
  k integer;
  out date[] := array[]::date[];
begin
  if p.fin_essai is null then return out; end if;
  n := (private.reglages()).semaines_essai;
  for k in reverse n..1 loop
    out := out || (p.fin_essai - k * 7);
  end loop;
  return out;
end $$;

create or replace function private.vue_semaine(p public.disciples, p_semaine date, p_offset integer, p_serie boolean) returns jsonb
language plpgsql stable security definer set search_path = public, private as $$
declare
  s public.suivi;
  r record;
  cases jsonb := '{}'::jsonb;
  amap jsonb;
  pmap jsonb;
  progs jsonb;
  en_cours boolean;
  calc jsonb;
  validee boolean;
  vue jsonb;
  cj jsonb := '[]'::jsonb;
  cs jsonb := '[]'::jsonb;
  prog_obj jsonb := null;
  ponct jsonb := null;
  c record;
  j text;
  ji integer;
  el text;
  i integer;
  prevus jsonb;
  jours jsonb;
  abs jsonb;
  elems jsonb;
  liste jsonb := '[]'::jsonb;
  prog jsonb;
  pr jsonb;
  auj integer := private.jour_courant();
  sem date[];
  idx integer;
  essai jsonb := null;
begin
  select * into s from public.suivi where disciple_id = p.id and semaine = p_semaine;
  if found then cases := s.cases; end if;
  amap := private.absences_map(p.id, p_semaine);
  pmap := private.presences_map(p.id, p_semaine);
  progs := private.programmes_semaine(p_semaine, private.eglise_de(p));
  en_cours := not private.semaine_cloturee(p_semaine);
  calc := private.calculer_score(cases, pmap, amap, progs, en_cours, auj);
  select * into r from private.reglages();
  validee := found and s.validation in ('Validé', 'Corrigé');
  for c in select * from private.lire_criteres(true) loop
    if c.type = 'jour' then
      prevus := '[]'::jsonb; jours := '[]'::jsonb; abs := '[]'::jsonb;
      ji := 0;
      foreach j in array private.jours() loop
        prevus := prevus || jsonb_build_array(j = any (c.jours_prevus));
        jours := jours || jsonb_build_array(private.case_vraie(cases, c.id || '_' || j));
        if amap ? (c.id || ':' || j) then
          abs := abs || jsonb_build_array(jsonb_build_object(
            'motif', amap -> (c.id || ':' || j) ->> 'motif',
            'precision', amap -> (c.id || ':' || j) ->> 'precision',
            'etat', amap -> (c.id || ':' || j) ->> 'etat'
          ));
        else
          abs := abs || 'null'::jsonb;
        end if;
        ji := ji + 1;
      end loop;
      cj := cj || jsonb_build_array(jsonb_build_object(
        'id', c.id, 'label', c.libelle, 'prevus', prevus, 'jours', jours, 'absences', abs
      ));
    elsif c.type = 'semaine' then
      elems := '[]'::jsonb;
      i := 1;
      foreach el in array c.elements loop
        elems := elems || jsonb_build_array(jsonb_build_object(
          'label', el, 'fait', private.case_vraie(cases, c.id || '_' || i)
        ));
        i := i + 1;
      end loop;
      cs := cs || jsonb_build_array(jsonb_build_object('id', c.id, 'label', c.libelle, 'elements', elems));
    elsif c.type = 'programmes' then
      liste := '[]'::jsonb;
      for prog in select value from jsonb_array_elements(progs) loop
        pr := pmap -> (prog ->> 'id');
        liste := liste || jsonb_build_array(jsonb_build_object(
          'id', prog ->> 'id', 'nom', prog ->> 'nom', 'horaire', prog ->> 'horaire',
          'type', prog ->> 'type', 'date', prog ->> 'date',
          'aVenir', p_offset = 0 and (prog ->> 'jour')::int > auj,
          'present', coalesce((pr ->> 'present')::boolean, false),
          'alHeure', coalesce((pr ->> 'alHeure')::boolean, false),
          'absence', case
            when amap ? ('programmes:' || (prog ->> 'id')) then jsonb_build_object(
              'motif', amap -> ('programmes:' || (prog ->> 'id')) ->> 'motif',
              'precision', amap -> ('programmes:' || (prog ->> 'id')) ->> 'precision',
              'etat', amap -> ('programmes:' || (prog ->> 'id')) ->> 'etat'
            ) else null end
        ));
      end loop;
      prog_obj := jsonb_build_object('label', c.libelle, 'liste', liste);
    elsif c.type = 'ponctualite' then
      ponct := jsonb_build_object('label', c.libelle);
    end if;
  end loop;
  if p.statut = 'Période d''essai' then
    sem := private.semaines_essai(p);
    idx := array_position(sem, private.semaine_id(0));
    essai := jsonb_build_object(
      'total', cardinality(sem),
      'numero', case
        when cardinality(sem) = 0 then 0
        when idx is not null then idx
        when private.semaine_id(0) < sem[1] then 0
        else cardinality(sem)
      end,
      'fin', coalesce(to_char(p.fin_essai, 'YYYY-MM-DD'), '')
    );
  end if;
  vue := jsonb_build_object(
    'weekId', to_char(p_semaine, 'YYYY-MM-DD'),
    'label', private.semaine_libelle(p_semaine),
    'offsetWeeks', p_offset,
    'canGoBack', p_offset > -26,
    'editable', p_offset > -2 and not validee,
    'statut', p.statut,
    'seuilActif', r.seuil_actif,
    'seuilCritique', r.seuil_critique,
    'jourCourant', case when p_offset = 0 then auj else 7 end,
    'cloturee', not en_cours,
    'joursEcoules', case when en_cours then auj + 1 else 7 end,
    'score', calc -> 'score',
    'detail', calc -> 'detail',
    'validation', case when found then s.validation else 'À valider' end,
    'commentaire', coalesce(s.commentaire_superviseur, ''),
    'motifs', jsonb_build_array('Maladie', 'Travail', 'Voyage', 'Autre'),
    'eglise', private.eglise_de(p),
    'autres', jsonb_build_object(
      'enseignements', coalesce(s.autres_enseignements, ''),
      'programmes', coalesce(s.autres_programmes, '')
    ),
    'criteresJour', cj,
    'criteresSemaine', cs,
    'programmes', prog_obj,
    'ponctualite', ponct,
    'serie', null,
    'essai', essai
  );
  if p_serie then
    declare cam record;
    begin
      select * into cam from private.lire_criteres(true) where id = 'commande_matin';
      if found then
        vue := vue || jsonb_build_object('serie', jsonb_build_object('label', cam.libelle, 'jours', private.serie_jours(p.id, cam.id)));
      end if;
    end;
  end if;
  return vue;
end $$;

create or replace function private.historique_disciple(p_id text, p_nb integer) returns jsonb
language plpgsql stable as $$
declare
  o integer;
  s date;
  l public.suivi;
  points jsonb := '[]'::jsonb;
begin
  for o in reverse (p_nb - 1)..0 loop
    s := private.semaine_id(-o);
    select * into l from public.suivi where disciple_id = p_id and semaine = s;
    points := points || jsonb_build_array(jsonb_build_object(
      'weekId', to_char(s, 'YYYY-MM-DD'),
      'label', to_char(s, 'DD/MM'),
      'long', private.semaine_libelle(s),
      'score', case when l.cle is null then null else l.score end,
      'validation', case when l.cle is null then null else l.validation end
    ));
  end loop;
  return points;
end $$;

-- Le libellé du graphique utilise jj/mm du lundi (les 2 derniers chiffres du jour
-- et le mois). to_char DD/MM correspond à s.slice(8,10)+'/'+s.slice(5,7) sur aaaa-mm-jj.

-- ---------------------------------------------------------------------------
-- Sessions
-- ---------------------------------------------------------------------------

create or replace function private.session_disciple(p_tous boolean) returns public.disciples
language plpgsql stable security definer set search_path = public, private as $$
declare
  d public.disciples;
begin
  if auth.uid() is null then
    raise exception 'Session expirée. Déconnectez-vous puis reconnectez-vous.';
  end if;
  select * into d from public.disciples where user_id = auth.uid();
  if not found then
    raise exception 'Session expirée. Déconnectez-vous puis reconnectez-vous.';
  end if;
  perform private.verifier_revocation(d.revoque_avant);
  if not p_tous and d.statut not in ('Période d''essai', 'Disciple actif', 'En observation', 'Zone critique') then
    raise exception 'Votre compte n''est pas actif (statut : %).', d.statut;
  end if;
  if not p_tous and not private.fiche_complete(d) then
    raise exception 'Complétez votre fiche de renseignement pour continuer.';
  end if;
  return d;
end $$;

create or replace function private.session_admin() returns void
language plpgsql stable security definer set search_path = public, private as $$
declare
  rev timestamptz;
begin
  if auth.uid() is null or not public.est_admin() then
    raise exception 'Accès réservé au superviseur. Reconnectez-vous.';
  end if;
  select revoque_avant into rev from private.superviseurs where user_id = auth.uid();
  perform private.verifier_revocation(rev);
end $$;

create or replace function private.profil_disciple(p public.disciples) returns jsonb
language sql stable as $$
  select jsonb_build_object(
    'status', case p.statut
      when 'Candidat' then 'pending'
      when 'Non retenu' then 'not_retained'
      when 'Retiré' then 'withdrawn'
      else 'ok' end,
    'token', 'supabase',
    'slug', p.id,
    'name', private.nom_affiche(p),
    'role', 'disciple',
    'statut', p.statut,
    'ficheComplete', private.fiche_complete(p)
  )
$$;

create or replace function private.trouver_disciple(p_id text) returns public.disciples
language plpgsql stable as $$
declare d public.disciples;
begin
  select * into d from public.disciples where id = p_id;
  return d;
end $$;

create or replace function private.journaliser(
  p_id text, p_user uuid, p_prenom text, p_ancien text, p_nouveau text, p_origine text, p_motif text
) returns void
language plpgsql security definer set search_path = public, private as $$
begin
  perform private.autoriser();
  insert into public.historique_statuts (disciple_id, user_id, prenom, ancien_statut, nouveau_statut, origine, motif)
  values (p_id, p_user, p_prenom, coalesce(p_ancien, ''), p_nouveau, p_origine, coalesce(p_motif, ''));
end $$;

create or replace function private.changer_statut(p public.disciples, p_nouveau text, p_origine text, p_motif text)
returns public.disciples
language plpgsql security definer set search_path = public, private as $$
declare d public.disciples := p;
begin
  if d.statut = p_nouveau then return d; end if;
  perform private.autoriser();
  update public.disciples
     set statut = p_nouveau, date_dernier_statut = now()
   where id = d.id
  returning * into d;
  perform private.journaliser(d.id, d.user_id, d.prenom, p.statut, p_nouveau, p_origine, p_motif);
  return d;
end $$;

create or replace function private.offset_vue(p jsonb) returns integer
language plpgsql immutable as $$
declare n integer;
begin
  if p is null or jsonb_typeof(p) = 'null' then return 0; end if;
  n := trunc((p #>> '{}')::numeric)::int;
  if n > 0 then n := 0; end if;
  if n < -26 then n := -26; end if;
  return n;
exception when others then
  return 0;
end $$;

create or replace function private.offset_modif(p jsonb) returns integer
language plpgsql immutable as $$
declare n integer := private.offset_vue(p);
begin
  if n > 0 or n <= -2 then
    raise exception 'Cette semaine ne peut plus être modifiée.';
  end if;
  return n;
end $$;

create or replace function private.arg_bool(p jsonb) returns boolean
language sql immutable as $$
  select private.est_vrai_json(p)
$$;

create or replace function private.preparer_ligne(p public.disciples, p_semaine date) returns public.suivi
language plpgsql as $$
declare s public.suivi;
begin
  s := private.assurer_suivi(p, p_semaine);
  if s.validation in ('Validé', 'Corrigé') then
    raise exception 'Le superviseur a déjà validé cette semaine. Elle ne peut plus être modifiée.';
  end if;
  return s;
end $$;

create or replace function private.apres_modif(p public.disciples, p_semaine date, p_offset integer) returns jsonb
language plpgsql as $$
begin
  perform private.recalculer(p, p_semaine, jsonb_build_object('validation', 'À valider'));
  return private.vue_semaine(p, p_semaine, p_offset, true);
end $$;

create or replace function private.stats_groupe() returns jsonb
language plpgsql security definer set search_path = public, private as $$
declare
  r record;
  sem date;
  scores integer[];
  n integer;
begin
  perform private.cloturer_semaines();
  sem := case when private.semaine_cloturee(private.semaine_id(0)) then private.semaine_id(0) else private.semaine_id(-1) end;
  select * into r from private.reglages();
  select coalesce(array_agg(s.score), array[]::integer[]) into scores
  from public.suivi s
  join public.disciples d on d.id = s.disciple_id
  where s.semaine = sem
    and d.statut in ('Période d''essai', 'Disciple actif', 'En observation', 'Zone critique');
  n := cardinality(scores);
  if n < 3 then
    return jsonb_build_object('disponible', false, 'semaine', private.semaine_libelle(sem), 'minimum', 3);
  end if;
  return jsonb_build_object(
    'disponible', true,
    'semaine', private.semaine_libelle(sem),
    'participants', n,
    'moyenne', round((select avg(x) from unnest(scores) x))::int,
    'vert', (select count(*) from unnest(scores) x where x >= r.seuil_actif),
    'seuilActif', r.seuil_actif
  );
end $$;

create or replace function private.ecrire_presence(
  p public.disciples, p_semaine date, p_programme text, p_present boolean, p_heure boolean
) returns void
language plpgsql security definer set search_path = public, private as $$
declare
  progs jsonb := private.programmes_semaine(p_semaine, private.eglise_de(p));
  prog jsonb;
  jour integer;
begin
  select value into prog from jsonb_array_elements(progs) where value ->> 'id' = p_programme limit 1;
  if prog is null then
    raise exception 'Ce programme n''existe pas pour cette semaine.';
  end if;
  jour := (prog ->> 'jour')::int;
  if p_present and p_semaine = private.semaine_id(0) and jour > private.jour_courant() then
    raise exception 'Ce programme n''a pas encore eu lieu.';
  end if;
  perform private.autoriser();
  insert into public.presences (cle, semaine, disciple_id, user_id, prenom, programme_id, present, al_heure, derniere_maj)
  values (
    to_char(p_semaine, 'YYYY-MM-DD') || '_' || p.id || '_' || p_programme,
    p_semaine, p.id, p.user_id, p.prenom, p_programme, p_present, p_present and p_heure, now()
  )
  on conflict (cle) do update set
    present = excluded.present,
    al_heure = excluded.al_heure,
    derniere_maj = now();
end $$;

create or replace function private.libelle_element(p_disciple text, p_semaine date, p_eglise text, p_critere text, p_element text) returns text
language plpgsql stable as $$
declare
  c record;
  prog jsonb;
  i integer;
begin
  if p_critere = 'programmes' then
    select value into prog
    from jsonb_array_elements(private.programmes_semaine(p_semaine, p_eglise))
    where value ->> 'id' = p_element limit 1;
    if prog is null then raise exception 'Programme inconnu pour cette semaine.'; end if;
    return (prog ->> 'nom') || case when coalesce(prog ->> 'date', '') <> '' then ' (' || (prog ->> 'date') || ')' else '' end;
  end if;
  select * into c from private.lire_criteres(true) where id = p_critere and type = 'jour';
  if not found then raise exception 'Ce critère n''existe plus. Rechargez la page.'; end if;
  i := array_position(private.jours(), p_element);
  if i is null or not (p_element = any (c.jours_prevus)) then
    raise exception 'Jour non prévu pour ce critère.';
  end if;
  return c.libelle || ' · ' || (private.jours_longs())[i];
end $$;

-- ---------------------------------------------------------------------------
-- Actions du disciple et connexion
-- ---------------------------------------------------------------------------

create or replace function private.op_preparer_inscription(p_args jsonb) returns jsonb
language plpgsql security definer set search_path = public, private, extensions as $$
declare
  v_prenom text := btrim(coalesce(p_args ->> 0, ''));
  v_nom text := btrim(coalesce(p_args ->> 1, ''));
  v_tel text := private.telephone_cm(p_args ->> 2);
  v_pin text := coalesce(p_args ->> 3, '');
  champs jsonb;
  v_email text;
  v_nonce text := replace(gen_random_uuid()::text, '-', '');
  v_salt text := gen_random_uuid()::text;
  existant public.disciples;
begin
  if length(v_prenom) < 2 then raise exception 'Indiquez votre prénom.'; end if;
  if length(v_nom) < 2 then raise exception 'Indiquez votre nom.'; end if;
  if v_tel = '' then raise exception 'Indiquez un numéro camerounais : 9 chiffres commençant par 6 (le +237 est facultatif).'; end if;
  if v_pin !~ '^[0-9]{4}$' then raise exception 'Le code doit contenir 4 chiffres.'; end if;
  champs := private.nettoyer_fiche(p_args -> 4);
  perform pg_advisory_xact_lock(hashtext('discipolat-tel-' || v_tel));
  select * into existant from public.disciples
   where private.cle_tel(telephone) = v_tel and statut <> 'Non retenu'
   order by date_inscription desc limit 1;
  if found then
    if existant.statut = 'Candidat' then
      raise exception 'Une demande existe déjà avec ce numéro. Elle attend la validation du superviseur.';
    end if;
    raise exception 'Ce numéro a déjà un compte. Connectez-vous avec votre numéro et votre code.';
  end if;
  v_email := private.email_disciple(v_tel);
  if exists (select 1 from auth.users u where lower(u.email) = lower(v_email)) then
    raise exception 'Une inscription avec ce numéro a été interrompue. Demandez au superviseur de la reprendre.';
  end if;
  delete from private.inscriptions where expire < now();
  insert into private.inscriptions (email, nonce, pin_hash, pin_salt, prenom, nom, telephone, fiche, expire)
  values (v_email, v_nonce, private.hacher_pin(v_pin, v_salt), v_salt, v_prenom, v_nom, private.formater_tel(v_tel), champs, now() + interval '20 minutes')
  on conflict (email) do update set
    nonce = excluded.nonce, pin_hash = excluded.pin_hash, pin_salt = excluded.pin_salt,
    prenom = excluded.prenom, nom = excluded.nom, telephone = excluded.telephone,
    fiche = excluded.fiche, expire = excluded.expire;
  return jsonb_build_object('email', v_email, 'nonce', v_nonce);
end $$;

create or replace function private.op_ouvrir_session(p_args jsonb) returns jsonb
language plpgsql security definer set search_path = public, private as $$
declare d public.disciples;
begin
  d := private.session_disciple(true);
  return private.profil_disciple(d);
end $$;

create or replace function private.op_connexion(p_args jsonb) returns jsonb
language plpgsql security definer set search_path = public, private, auth, extensions as $$
declare
  tel text := private.telephone_cm(p_args ->> 0);
  pin text := coalesce(p_args ->> 1, '');
  d public.disciples;
  secret text;
  profil jsonb;
begin
  if tel = '' then raise exception 'Indiquez un numéro camerounais : 9 chiffres commençant par 6 (le +237 est facultatif).'; end if;
  if pin !~ '^[0-9]{4}$' then raise exception 'Le code doit contenir 4 chiffres.'; end if;
  perform private.verifier_blocage('tel_' || tel);
  select * into d from public.disciples
   where private.cle_tel(telephone) = tel and statut <> 'Non retenu'
   order by date_inscription desc limit 1;
  if not found then
    select * into d from public.disciples
     where private.cle_tel(telephone) = tel
     order by date_inscription desc limit 1;
  end if;
  if not found or not private.verifier_pin(pin, d.pin_salt, d.pin_hash) then
    perform private.enregistrer_echec('tel_' || tel);
    return jsonb_build_object('status', 'wrong_pin');
  end if;
  perform private.effacer_echecs('tel_' || tel);
  secret := private.nouveau_secret(d.user_id);
  profil := private.profil_disciple(d);
  return profil || jsonb_build_object('auth', jsonb_build_object(
    'mode', 'password', 'email', (select email from auth.users where id = d.user_id), 'password', secret
  ));
end $$;

create or replace function private.op_login_admin(p_args jsonb) returns jsonb
language plpgsql security definer set search_path = public, private, auth, extensions as $$
declare
  slug text := coalesce(p_args ->> 0, '');
  pin text := coalesce(p_args ->> 1, '');
  espace text := coalesce(p_args ->> 2, '');
  v_cle text;
  v_hash text;
  v_salt text;
  v_status text := 'ok';
  v_email text := private.email_superviseur();
  uid uuid;
  secret text;
  v_nonce text;
begin
  if slug <> 'admin' then
    raise exception 'Connectez-vous avec votre numéro de téléphone.';
  end if;
  v_cle := coalesce(private.secret('CleSuperviseur'), '');
  if v_cle = '' or espace <> v_cle then
    raise exception 'Espace réservé au superviseur.';
  end if;
  if pin !~ '^[0-9]{4}$' then raise exception 'Le code doit contenir 4 chiffres.'; end if;
  perform private.verifier_blocage('admin');
  perform pg_advisory_xact_lock(hashtext('discipolat-admin'));
  v_hash := coalesce(private.secret('AdminPinHash'), '');
  v_salt := coalesce(private.secret('AdminPinSalt'), '');
  if v_hash = '' then
    v_salt := gen_random_uuid()::text;
    perform private.ecrire_secret('AdminPinSalt', v_salt);
    perform private.ecrire_secret('AdminPinHash', private.hacher_pin(pin, v_salt));
    v_status := 'created';
  elsif not private.verifier_pin(pin, v_salt, v_hash) then
    perform private.enregistrer_echec('admin');
    return jsonb_build_object('status', 'wrong_pin');
  end if;
  perform private.effacer_echecs('admin');
  select u.id into uid from auth.users u where lower(u.email) = lower(v_email);
  if uid is null then
    delete from private.nonces_superviseur where expire < now();
    v_nonce := replace(gen_random_uuid()::text, '-', '');
    insert into private.nonces_superviseur (nonce, expire) values (v_nonce, now() + interval '20 minutes');
    return jsonb_build_object(
      'status', v_status, 'token', 'supabase', 'slug', 'admin', 'name', 'Superviseur', 'role', 'admin',
      'auth', jsonb_build_object('mode', 'signup', 'email', v_email, 'nonce', v_nonce)
    );
  end if;
  insert into private.superviseurs (user_id) values (uid) on conflict do nothing;
  secret := private.nouveau_secret(uid);
  return jsonb_build_object(
    'status', v_status, 'token', 'supabase', 'slug', 'admin', 'name', 'Superviseur', 'role', 'admin',
    'auth', jsonb_build_object('mode', 'password', 'email', v_email, 'password', secret)
  );
end $$;

create or replace function private.op_get_mon_statut(p_args jsonb) returns jsonb
language plpgsql security definer set search_path = public, private as $$
declare d public.disciples := private.session_disciple(true);
begin
  return jsonb_build_object('statut', d.statut, 'name', private.nom_affiche(d), 'ficheComplete', private.fiche_complete(d));
end $$;

create or replace function private.op_get_programmes_eglise(p_args jsonb) returns jsonb
language plpgsql stable security definer set search_path = public, private as $$
declare e text := btrim(coalesce(p_args ->> 0, ''));
begin
  if length(e) < 2 then return '[]'::jsonb; end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object('nom', x ->> 'nom', 'horaire', x ->> 'horaire'))
    from jsonb_array_elements(private.programmes_eglise(e)) x
  ), '[]'::jsonb);
end $$;

create or replace function private.op_get_ma_fiche(p_args jsonb) returns jsonb
language plpgsql security definer set search_path = public, private as $$
declare d public.disciples := private.session_disciple(true);
begin
  return jsonb_build_object(
    'fiche', private.fiche_de(d),
    'complete', private.fiche_complete(d),
    'programmes', coalesce((
      select jsonb_agg(jsonb_build_object('nom', x ->> 'nom', 'horaire', x ->> 'horaire'))
      from jsonb_array_elements(private.programmes_eglise(private.eglise_de(d))) x
    ), '[]'::jsonb)
  );
end $$;

create or replace function private.op_enregistrer_fiche(p_args jsonb) returns jsonb
language plpgsql security definer set search_path = public, private as $$
declare
  d public.disciples := private.session_disciple(true);
  champs jsonb := private.nettoyer_fiche(p_args -> 1);
begin
  perform pg_advisory_xact_lock(hashtext('discipolat-eglise-' || (champs ->> 'Eglise')));
  perform private.assurer_programmes(champs ->> 'Eglise', champs -> 'programmes');
  perform private.autoriser();
  update public.disciples set
    eglise = champs ->> 'Eglise', baptise = champs ->> 'Baptise', formations = champs ->> 'Formations',
    star = champs ->> 'Star', famille_impact = champs ->> 'FamilleImpact', famille_disciples = champs ->> 'FamilleDisciples'
  where id = d.id
  returning * into d;
  return jsonb_build_object('statut', d.statut, 'name', private.nom_affiche(d), 'ficheComplete', private.fiche_complete(d));
end $$;

create or replace function private.op_get_my_week(p_args jsonb) returns jsonb
language plpgsql security definer set search_path = public, private as $$
declare
  d public.disciples := private.session_disciple(false);
  off integer := private.offset_vue(p_args -> 1);
  sem date := private.semaine_id(off);
  vue jsonb;
begin
  perform private.cloturer_semaines();
  vue := private.vue_semaine(d, sem, off, true);
  return vue || jsonb_build_object('groupe', private.stats_groupe());
end $$;

create or replace function private.op_get_my_history(p_args jsonb) returns jsonb
language plpgsql security definer set search_path = public, private as $$
declare d public.disciples := private.session_disciple(false);
begin
  perform private.cloturer_semaines();
  return private.historique_disciple(d.id, 8);
end $$;

create or replace function private.op_set_critere_jour(p_args jsonb) returns jsonb
language plpgsql security definer set search_path = public, private as $$
declare
  d public.disciples := private.session_disciple(false);
  off integer := private.offset_modif(p_args -> 1);
  cid text := coalesce(p_args ->> 2, '');
  jour text := coalesce(p_args ->> 3, '');
  sem date := private.semaine_id(off);
  s public.suivi;
  c record;
begin
  if array_position(private.jours(), jour) is null then raise exception 'Jour inconnu.'; end if;
  if off = 0 and array_position(private.jours(), jour) - 1 > private.jour_courant() then
    raise exception 'Vous ne pouvez pas cocher un jour qui n''est pas encore arrivé.';
  end if;
  select * into c from private.lire_criteres(true) where id = cid and type = 'jour';
  if not found then raise exception 'Ce critère n''existe plus. Rechargez la page.'; end if;
  if not (jour = any (c.jours_prevus)) then raise exception 'Ce jour n''est pas prévu pour ce critère.'; end if;
  s := private.preparer_ligne(d, sem);
  perform private.autoriser();
  update public.suivi set cases = cases || jsonb_build_object(cid || '_' || jour, private.arg_bool(p_args -> 4))
   where cle = s.cle;
  return private.apres_modif(d, sem, off);
end $$;

create or replace function private.op_set_critere_semaine(p_args jsonb) returns jsonb
language plpgsql security definer set search_path = public, private as $$
declare
  d public.disciples := private.session_disciple(false);
  off integer := private.offset_modif(p_args -> 1);
  cid text := coalesce(p_args ->> 2, '');
  idx integer := trunc(coalesce((p_args ->> 3)::numeric, -1));
  sem date := private.semaine_id(off);
  s public.suivi;
  c record;
begin
  select * into c from private.lire_criteres(true) where id = cid and type = 'semaine';
  if not found then raise exception 'Ce critère n''existe plus. Rechargez la page.'; end if;
  if idx < 0 or idx >= cardinality(c.elements) then raise exception 'Case inconnue.'; end if;
  s := private.preparer_ligne(d, sem);
  perform private.autoriser();
  update public.suivi set cases = cases || jsonb_build_object(cid || '_' || (idx + 1), private.arg_bool(p_args -> 4))
   where cle = s.cle;
  return private.apres_modif(d, sem, off);
end $$;

create or replace function private.op_set_presence(p_args jsonb) returns jsonb
language plpgsql security definer set search_path = public, private as $$
declare
  d public.disciples := private.session_disciple(false);
  off integer := private.offset_modif(p_args -> 1);
  sem date := private.semaine_id(off);
  present boolean := private.arg_bool(p_args -> 3);
begin
  perform private.preparer_ligne(d, sem);
  perform private.ecrire_presence(d, sem, coalesce(p_args ->> 2, ''), present, present and private.arg_bool(p_args -> 4));
  return private.apres_modif(d, sem, off);
end $$;

create or replace function private.op_declarer_absence(p_args jsonb) returns jsonb
language plpgsql security definer set search_path = public, private as $$
declare
  d public.disciples := private.session_disciple(false);
  off integer := private.offset_modif(p_args -> 1);
  cid text := coalesce(p_args ->> 2, '');
  element text := coalesce(p_args ->> 3, '');
  motif text := coalesce(p_args ->> 4, '');
  prec text := left(btrim(coalesce(p_args ->> 5, '')), 200);
  sem date := private.semaine_id(off);
  amap jsonb;
  lib text;
  aid text;
begin
  if motif not in ('Maladie', 'Travail', 'Voyage', 'Autre') then
    raise exception 'Choisissez un motif : Maladie, Travail, Voyage, Autre.';
  end if;
  if motif = 'Autre' and prec = '' then raise exception 'Précisez le motif.'; end if;
  perform private.preparer_ligne(d, sem);
  lib := private.libelle_element(d.id, sem, private.eglise_de(d), cid, element);
  amap := private.absences_map(d.id, sem);
  if coalesce(amap -> (cid || ':' || element) ->> 'etat', '') = 'Acceptée' then
    raise exception 'Cette absence a déjà été acceptée par le superviseur.';
  end if;
  perform private.autoriser();
  if amap ? (cid || ':' || element) then
    update public.absences set etat = 'Annulée', date_decision = now()
     where id = amap -> (cid || ':' || element) ->> 'id';
  end if;
  aid := substr(replace(gen_random_uuid()::text, '-', ''), 1, 12);
  insert into public.absences (
    id, disciple_id, user_id, prenom, semaine, critere, element, libelle, motif, precision_motif, etat
  ) values (
    aid, d.id, d.user_id, d.prenom, sem, cid, element, lib, motif, prec, 'En attente'
  );
  return private.apres_modif(d, sem, off);
end $$;

create or replace function private.op_annuler_absence(p_args jsonb) returns jsonb
language plpgsql security definer set search_path = public, private as $$
declare
  d public.disciples := private.session_disciple(false);
  off integer := private.offset_modif(p_args -> 1);
  sem date := private.semaine_id(off);
  amap jsonb;
begin
  perform private.preparer_ligne(d, sem);
  amap := private.absences_map(d.id, sem);
  if amap ? ((p_args ->> 2) || ':' || (p_args ->> 3)) then
    if amap -> ((p_args ->> 2) || ':' || (p_args ->> 3)) ->> 'etat' = 'Acceptée' then
      raise exception 'Cette absence a déjà été acceptée : demandez au superviseur.';
    end if;
    perform private.autoriser();
    update public.absences set etat = 'Annulée', date_decision = now()
     where id = amap -> ((p_args ->> 2) || ':' || (p_args ->> 3)) ->> 'id';
  end if;
  return private.apres_modif(d, sem, off);
end $$;

create or replace function private.op_set_autres(p_args jsonb) returns jsonb
language plpgsql security definer set search_path = public, private as $$
declare
  d public.disciples := private.session_disciple(false);
  off integer := private.offset_modif(p_args -> 1);
  sem date := private.semaine_id(off);
  s public.suivi;
begin
  s := private.preparer_ligne(d, sem);
  perform private.autoriser();
  update public.suivi set
    autres_enseignements = left(btrim(coalesce(p_args ->> 2, '')), 300),
    autres_programmes = left(btrim(coalesce(p_args ->> 3, '')), 300)
  where cle = s.cle;
  return private.apres_modif(d, sem, off);
end $$;

-- ---------------------------------------------------------------------------
-- Espace superviseur
-- ---------------------------------------------------------------------------

create or replace function private.transitions(p_statut text) returns text[]
language sql immutable as $$
  select case p_statut
    when 'Période d''essai' then array['Disciple actif', 'Non retenu']
    when 'Disciple actif' then array['En observation', 'Retiré']
    when 'En observation' then array['Disciple actif', 'Retiré']
    when 'Zone critique' then array['Disciple actif', 'En observation', 'Retiré']
    when 'Retiré' then array['Disciple actif']
    when 'Non retenu' then array['Candidat']
    else array[]::text[]
  end
$$;

create or replace function private.zone_de(p_score integer, p_actif integer, p_critique integer) returns text
language sql immutable as $$
  select case
    when p_score is null then 'aucune'
    when p_score >= p_actif then 'vert'
    when p_score >= p_critique then 'orange'
    else 'rouge'
  end
$$;

create or replace function private.lundi_de(p timestamptz) returns date
language sql stable as $$
  select case when p is null then null else
    ((p at time zone 'Africa/Douala')::date
      - (extract(isodow from (p at time zone 'Africa/Douala'))::int - 1))
  end
$$;

create or replace function private.bilan_essai(p public.disciples) returns jsonb
language plpgsql stable security definer set search_path = public, private as $$
declare
  sem date[] := private.semaines_essai(p);
  r record;
  s date;
  sc integer;
  liste jsonb := '[]'::jsonb;
  passees integer := 0;
  somme integer := 0;
  moyenne integer := 0;
  termine boolean;
begin
  select * into r from private.reglages();
  foreach s in array sem loop
    select score into sc from public.suivi where cle = to_char(s, 'YYYY-MM-DD') || '_' || p.id;
    liste := liste || jsonb_build_array(jsonb_build_object(
      'weekId', to_char(s, 'YYYY-MM-DD'),
      'label', private.semaine_libelle(s),
      'score', case when sc is null and not found then null else sc end
    ));
    -- found is not reliable after select into in a loop; use a flag
  end loop;
  -- Recompute closed-week average explicitly.
  passees := 0;
  somme := 0;
  foreach s in array sem loop
    if private.semaine_cloturee(s) then
      select score into sc from public.suivi where cle = to_char(s, 'YYYY-MM-DD') || '_' || p.id;
      somme := somme + coalesce(sc, 0);
      passees := passees + 1;
    end if;
  end loop;
  if passees > 0 then moyenne := round(somme::numeric / passees)::int; end if;
  termine := p.fin_essai is not null and private.semaine_id(0) >= p.fin_essai;
  return jsonb_build_object(
    'semaines', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'weekId', to_char(s2, 'YYYY-MM-DD'),
        'label', private.semaine_libelle(s2),
        'score', (select su.score from public.suivi su where su.cle = to_char(s2, 'YYYY-MM-DD') || '_' || p.id)
      ) order by s2), '[]'::jsonb)
      from unnest(sem) s2
    ),
    'moyenne', moyenne,
    'passees', passees,
    'termine', termine,
    'fin', coalesce(to_char(p.fin_essai, 'YYYY-MM-DD'), ''),
    'reussi', moyenne >= r.seuil_actif
  );
end $$;

create or replace function private.verifier_zones() returns jsonb
language plpgsql security definer set search_path = public, private as $$
declare
  r record;
  d public.disciples;
  depuis date;
  o integer;
  s date;
  sc integer;
  liste integer[];
  abandon boolean;
  toutes_crit boolean;
  toutes_sous boolean;
  detail text;
  changes jsonb := '[]'::jsonb;
  vers text;
begin
  perform pg_advisory_xact_lock(hashtext('discipolat-zones'));
  select * into r from private.reglages();
  for d in select * from public.disciples where statut in ('Disciple actif', 'En observation') loop
    depuis := private.lundi_de(d.date_dernier_statut);
    liste := array[]::integer[];
    abandon := false;
    for o in 1..r.semaines_zone loop
      s := private.semaine_id(-o);
      if depuis is not null and s <= depuis then
        abandon := true;
        exit;
      end if;
      select score into sc from public.suivi where cle = to_char(s, 'YYYY-MM-DD') || '_' || d.id;
      if not found then sc := 0; end if;
      liste := liste || sc;
    end loop;
    if abandon or cardinality(liste) = 0 then continue; end if;
    toutes_crit := true;
    toutes_sous := true;
    foreach sc in array liste loop
      if sc >= r.seuil_critique then toutes_crit := false; end if;
      if sc >= r.seuil_actif then toutes_sous := false; end if;
    end loop;
    -- Plus ancienne semaine d'abord, comme l'ancien reverse().
    select string_agg(t.x::text || ' %', ', ' order by t.ord desc) into detail
    from unnest(liste) with ordinality as t(x, ord);
    vers := null;
    if toutes_crit then
      vers := 'Zone critique';
      d := private.changer_statut(d, vers, 'Automatique',
        'Sous ' || r.seuil_critique || ' % pendant ' || r.semaines_zone || ' semaines (' || coalesce(detail, '') || ')');
    elsif toutes_sous and d.statut = 'Disciple actif' then
      vers := 'En observation';
      d := private.changer_statut(d, vers, 'Automatique',
        'Entre ' || r.seuil_critique || ' et ' || (r.seuil_actif - 1) || ' % pendant ' || r.semaines_zone || ' semaines (' || coalesce(detail, '') || ')');
    end if;
    if vers is not null then
      changes := changes || jsonb_build_array(jsonb_build_object(
        'nom', private.nom_affiche(d), 'slug', d.id, 'vers', vers
      ));
    end if;
  end loop;
  return changes;
end $$;

create or replace function private.historique_equipe(p_nb integer) returns jsonb
language plpgsql stable as $$
declare
  o integer;
  s date;
  moy numeric;
  n integer;
  points jsonb := '[]'::jsonb;
begin
  for o in reverse (p_nb - 1)..0 loop
    s := private.semaine_id(-o);
    select round(avg(su.score))::int, count(*) into moy, n
    from public.suivi su
    join public.disciples d on d.id = su.disciple_id
    where su.semaine = s
      and d.statut in ('Période d''essai', 'Disciple actif', 'En observation', 'Zone critique');
    points := points || jsonb_build_array(jsonb_build_object(
      'weekId', to_char(s, 'YYYY-MM-DD'),
      'label', to_char(s, 'DD/MM'),
      'long', private.semaine_libelle(s),
      'score', case when n = 0 then null else moy end,
      'participants', n
    ));
  end loop;
  return points;
end $$;

create or replace function private.dashboard(p_offset integer) returns jsonb
language plpgsql security definer set search_path = public, private as $$
declare
  r record;
  sem date := private.semaine_id(p_offset);
  passee date := private.semaine_id(-1);
  en_cours boolean;
  changes jsonb;
  rows jsonb;
  alertes jsonb := '[]'::jsonb;
  d public.disciples;
  ch jsonb;
  l public.suivi;
  sc integer;
  b jsonb;
  n_abs integer;
  n_att integer;
begin
  perform private.session_admin();
  perform private.cloturer_semaines();
  changes := private.verifier_zones();
  select * into r from private.reglages();
  en_cours := not private.semaine_cloturee(sem);
  select coalesce(jsonb_agg(x.obj order by (x.obj ->> 'percent')::int desc, x.obj ->> 'name'), '[]'::jsonb)
    into rows
  from (
    select jsonb_build_object(
      'slug', di.id,
      'name', private.nom_affiche(di),
      'statut', di.statut,
      'percent', coalesce(s.score, 0),
      'zone', case
        when en_cours then 'encours'
        when s.cle is null then 'aucune'
        else private.zone_de(s.score, r.seuil_actif, r.seuil_critique)
      end,
      'rempli', s.cle is not null,
      'validation', coalesce(s.validation, 'Non rempli')
    ) as obj
    from public.disciples di
    left join public.suivi s on s.disciple_id = di.id and s.semaine = sem
    where di.statut in ('Période d''essai', 'Disciple actif', 'En observation', 'Zone critique')
  ) x;
  for ch in select value from jsonb_array_elements(changes) loop
    alertes := alertes || jsonb_build_array(jsonb_build_object(
      'type', case when ch ->> 'vers' = 'Zone critique' then 'critique' else 'observation' end,
      'slug', ch ->> 'slug',
      'texte', (ch ->> 'nom') || ' passe ' ||
        case when ch ->> 'vers' = 'Zone critique' then 'en zone critique' else 'en observation' end ||
        ' (' || r.semaines_zone || ' semaines de suite).'
    ));
  end loop;
  for d in
    select * from public.disciples
    where statut in ('Période d''essai', 'Disciple actif', 'En observation', 'Zone critique')
  loop
    if d.statut = 'Zone critique' and not exists (
      select 1 from jsonb_array_elements(changes) c where c ->> 'slug' = d.id
    ) then
      alertes := alertes || jsonb_build_array(jsonb_build_object(
        'type', 'critique', 'slug', d.id, 'texte', private.nom_affiche(d) || ' est en zone critique.'
      ));
    end if;
    if d.statut in ('En observation', 'Zone critique') then
      select * into l from public.suivi where cle = to_char(passee, 'YYYY-MM-DD') || '_' || d.id;
      if found and l.score >= r.seuil_actif then
        alertes := alertes || jsonb_build_array(jsonb_build_object(
          'type', 'remonte', 'slug', d.id,
          'texte', private.nom_affiche(d) || ' est repassé(e) à ' || l.score || ' % la semaine dernière. Proposer le retour en Disciple actif ?'
        ));
      end if;
    end if;
    if d.statut = 'Période d''essai' then
      b := private.bilan_essai(d);
      if coalesce((b ->> 'termine')::boolean, false) then
        if coalesce((b ->> 'reussi')::boolean, false) then
          alertes := alertes || jsonb_build_array(jsonb_build_object(
            'type', 'essai_ok', 'slug', d.id,
            'texte', 'Fin d''essai : ' || private.nom_affiche(d) || ' a une moyenne de ' || (b ->> 'moyenne') || ' %. Le confirmer Disciple ?'
          ));
        else
          alertes := alertes || jsonb_build_array(jsonb_build_object(
            'type', 'essai_ko', 'slug', d.id,
            'texte', 'Fin d''essai : ' || private.nom_affiche(d) || ' a une moyenne de ' || (b ->> 'moyenne') || ' %. Prolonger l''essai ou « Non retenu » ?'
          ));
        end if;
      end if;
    end if;
  end loop;
  select count(*) into n_abs from public.absences where etat = 'En attente';
  if n_abs > 0 then
    alertes := alertes || jsonb_build_array(jsonb_build_object(
      'type', 'absences',
      'texte', n_abs || ' motif' || case when n_abs > 1 then 's' else '' end || ' d''absence à examiner.'
    ));
  end if;
  select count(*) into n_att from public.disciples where statut = 'Candidat';
  return jsonb_build_object(
    'label', private.semaine_libelle(sem),
    'offsetWeeks', p_offset,
    'canGoBack', p_offset > -26,
    'seuilActif', r.seuil_actif,
    'seuilCritique', r.seuil_critique,
    'enCours', en_cours,
    'joursEcoules', case when en_cours then private.jour_courant() + 1 else 7 end,
    'average', coalesce((
      select round(avg((x ->> 'percent')::numeric))::int
      from jsonb_array_elements(rows) x where (x ->> 'rempli')::boolean
    ), 0),
    'vert', (select count(*) from jsonb_array_elements(rows) x where x ->> 'zone' = 'vert'),
    'orange', (select count(*) from jsonb_array_elements(rows) x where x ->> 'zone' = 'orange'),
    'rouge', (select count(*) from jsonb_array_elements(rows) x where x ->> 'zone' = 'rouge'),
    'aValider', (select count(*) from jsonb_array_elements(rows) x where x ->> 'validation' = 'À valider'),
    'enAttente', n_att,
    'absencesEnAttente', n_abs,
    'alertes', alertes,
    'rows', rows,
    'autres', coalesce((
      select jsonb_agg(jsonb_build_object(
        'slug', id, 'name', btrim(prenom || ' ' || nom), 'statut', statut,
        'depuis', private.fmt_date(date_dernier_statut)
      ) order by nom, prenom)
      from public.disciples where statut in ('Retiré', 'Non retenu')
    ), '[]'::jsonb),
    'teamHistory', private.historique_equipe(8)
  );
end $$;

create or replace function private.leader_detail(p_id text, p_offset integer) returns jsonb
language plpgsql security definer set search_path = public, private as $$
declare
  d public.disciples;
  sem date := private.semaine_id(p_offset);
  vue jsonb;
begin
  perform private.session_admin();
  d := private.trouver_disciple(p_id);
  if d.id is null then raise exception 'Disciple introuvable.'; end if;
  vue := private.vue_semaine(d, sem, p_offset, true);
  vue := vue || jsonb_build_object('editable', true);
  return jsonb_build_object(
    'slug', d.id,
    'name', private.nom_affiche(d),
    'telephone', d.telephone,
    'statut', d.statut,
    'inscrit', private.fmt_date(d.date_inscription),
    'note', d.note_superviseur,
    'fiche', private.fiche_de(d),
    'ficheComplete', private.fiche_complete(d),
    'eglise', private.eglise_de(d),
    'transitions', to_jsonb(private.transitions(d.statut)),
    'essai', case when d.statut = 'Période d''essai' then private.bilan_essai(d) else null end,
    'semaine', vue,
    'history', private.historique_disciple(d.id, 12),
    'statuts', coalesce((
      select jsonb_agg(jsonb_build_object(
        'date', private.fmt_date(h.horodatage),
        'de', h.ancien_statut,
        'vers', h.nouveau_statut,
        'origine', h.origine,
        'motif', h.motif
      ) order by h.horodatage desc)
      from public.historique_statuts h where h.disciple_id = d.id
    ), '[]'::jsonb)
  );
end $$;

create or replace function private.op_admin_dashboard(p_args jsonb) returns jsonb
language plpgsql as $$
begin
  return private.dashboard(private.offset_vue(p_args -> 1));
end $$;

create or replace function private.op_inscriptions(p_args jsonb) returns jsonb
language plpgsql security definer set search_path = public, private as $$
begin
  perform private.session_admin();
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', id, 'name', btrim(prenom || ' ' || nom), 'telephone', telephone,
      'date', private.fmt_date(date_inscription), 'fiche', private.fiche_de(disciples)
    ) order by date_inscription)
    from public.disciples where statut = 'Candidat'
  ), '[]'::jsonb);
end $$;

create or replace function private.op_valider_inscription(p_args jsonb) returns jsonb
language plpgsql security definer set search_path = public, private as $$
declare
  d public.disciples;
  decision text := coalesce(p_args ->> 2, '');
  motif text := coalesce(p_args ->> 3, '');
  fin date;
begin
  perform private.session_admin();
  d := private.trouver_disciple(p_args ->> 1);
  if d.id is null then raise exception 'Disciple introuvable.'; end if;
  if d.statut <> 'Candidat' then
    raise exception 'Cette demande a déjà été traitée (statut : %).', d.statut;
  end if;
  if decision = 'accepter' then
    fin := private.semaine_id(0) + (1 + (private.reglages()).semaines_essai) * 7;
    d := private.changer_statut(d, 'Période d''essai', 'Superviseur',
      case when btrim(motif) = '' then 'Inscription validée, début de la période d''essai' else motif end);
    perform private.autoriser();
    update public.disciples set date_validation = now(), fin_essai = fin where id = d.id;
    return jsonb_build_object('id', d.id, 'name', private.nom_affiche(d), 'statut', 'Période d''essai', 'finEssai', to_char(fin, 'YYYY-MM-DD'));
  end if;
  d := private.changer_statut(d, 'Non retenu', 'Superviseur',
    case when btrim(motif) = '' then 'Inscription non retenue' else motif end);
  return jsonb_build_object('id', d.id, 'name', private.nom_affiche(d), 'statut', 'Non retenu');
end $$;

create or replace function private.op_absences(p_args jsonb) returns jsonb
language plpgsql security definer set search_path = public, private as $$
begin
  perform private.session_admin();
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', a.id, 'slug', a.disciple_id,
      'name', coalesce(nullif(btrim(d.prenom || ' ' || d.nom), ''), a.prenom),
      'semaine', private.semaine_libelle(a.semaine),
      'libelle', a.libelle, 'motif', a.motif, 'precision', a.precision_motif,
      'date', private.fmt_date(a.date_demande)
    ) order by a.date_demande)
    from public.absences a
    left join public.disciples d on d.id = a.disciple_id
    where a.etat = 'En attente'
  ), '[]'::jsonb);
end $$;

create or replace function private.op_decider_absence(p_args jsonb) returns jsonb
language plpgsql security definer set search_path = public, private as $$
declare
  a public.absences;
  d public.disciples;
  accepter boolean := private.arg_bool(p_args -> 2);
begin
  perform private.session_admin();
  select * into a from public.absences where id = coalesce(p_args ->> 1, '');
  if not found then raise exception 'Motif introuvable.'; end if;
  if a.etat <> 'En attente' then raise exception 'Ce motif a déjà été traité.'; end if;
  perform private.autoriser();
  update public.absences
     set etat = case when accepter then 'Acceptée' else 'Refusée' end, date_decision = now()
   where id = a.id;
  d := private.trouver_disciple(a.disciple_id);
  if d.id is not null then
    perform private.recalculer(d, a.semaine, '{}'::jsonb);
  end if;
  return private.op_absences('[]'::jsonb);
end $$;

create or replace function private.liste_programmes() returns jsonb
language sql stable as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', id, 'nom', nom, 'type', type, 'horaire', horaire,
    'date', case when date_prog is null then '' else to_char(date_prog, 'DD/MM/YYYY') end,
    'semaine', coalesce(to_char(semaine, 'YYYY-MM-DD'), ''),
    'eglise', private.eglise_programme(eglise, type),
    'ordre', ordre
  ) order by private.eglise_programme(eglise, type), case when type = 'fixe' then 0 else 1 end, ordre, semaine, id), '[]'::jsonb)
  from public.programmes
  where actif and (type = 'fixe' or semaine >= private.semaine_id(-4))
$$;

create or replace function private.eglises_connues() returns jsonb
language sql stable as $$
  select to_jsonb(array(
    select e from (
      select unnest(private.eglises_base()) as e
      union
      select btrim(eglise) from public.disciples where btrim(coalesce(eglise, '')) <> ''
      union
      select private.eglise_programme(eglise, type) from public.programmes where private.eglise_programme(eglise, type) <> ''
    ) q
    order by e
  ))
$$;

create or replace function private.op_get_reglages(p_args jsonb) returns jsonb
language plpgsql security definer set search_path = public, private as $$
declare r record;
begin
  perform private.session_admin();
  select * into r from private.reglages();
  return jsonb_build_object(
    'seuilActif', r.seuil_actif,
    'seuilCritique', r.seuil_critique,
    'semainesEssai', r.semaines_essai,
    'semainesZone', r.semaines_zone,
    'criteres', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', id, 'label', libelle, 'type', type, 'elements', to_jsonb(elements),
        'joursPrevus', to_jsonb(jours_prevus), 'poids', poids, 'actif', actif, 'ordre', ordre
      ) order by ordre, id)
      from private.lire_criteres(false)
    ), '[]'::jsonb),
    'programmes', private.liste_programmes(),
    'eglises', private.eglises_connues()
  );
end $$;

create or replace function private.op_set_reglages(p_args jsonb) returns jsonb
language plpgsql security definer set search_path = public, private as $$
declare
  v jsonb := p_args -> 1;
  a integer := round(coalesce((v ->> 'seuilActif')::numeric, 0));
  c integer := round(coalesce((v ->> 'seuilCritique')::numeric, -1));
  e integer := round(coalesce((v ->> 'semainesEssai')::numeric, 0));
  z integer := round(coalesce((v ->> 'semainesZone')::numeric, 0));
begin
  perform private.session_admin();
  if not (a > 0 and a <= 100) then raise exception 'Le seuil « Disciple actif » doit être entre 1 et 100 %%.'; end if;
  if not (c >= 0 and c < a) then raise exception 'Le seuil critique doit être plus bas que le seuil « Disciple actif ».'; end if;
  if not (e >= 1 and e <= 12) then raise exception 'La période d''essai doit durer entre 1 et 12 semaines.'; end if;
  if not (z >= 1 and z <= 8) then raise exception 'Le nombre de semaines avant changement de zone doit être entre 1 et 8.'; end if;
  perform private.autoriser();
  insert into public.reglages (cle, valeur) values
    ('SeuilActif', a::text), ('SeuilCritique', c::text), ('SemainesEssai', e::text), ('SemainesZone', z::text)
  on conflict (cle) do update set valeur = excluded.valeur;
  return private.op_get_reglages('[]'::jsonb);
end $$;

create or replace function private.op_ajouter_programme_eglise(p_args jsonb) returns jsonb
language plpgsql security definer set search_path = public, private as $$
declare
  eglise text := btrim(coalesce(p_args ->> 1, ''));
  liste jsonb;
begin
  perform private.session_admin();
  if length(eglise) < 2 then raise exception 'Choisissez l''église.'; end if;
  liste := private.nettoyer_programmes(jsonb_build_array(jsonb_build_object(
    'nom', p_args ->> 2, 'jour', p_args ->> 3, 'heure', p_args ->> 4
  )));
  perform pg_advisory_xact_lock(hashtext('discipolat-eglise-' || eglise));
  perform private.creer_programmes_eglise(eglise, liste);
  return private.liste_programmes();
end $$;

create or replace function private.op_ajouter_programme_optionnel(p_args jsonb) returns jsonb
language plpgsql security definer set search_path = public, private as $$
declare
  nom text := btrim(coalesce(p_args ->> 1, ''));
  jour date;
  sem date;
  base text;
  pid text;
  n integer := 2;
  eglise text := btrim(coalesce(p_args ->> 3, ''));
begin
  perform private.session_admin();
  if length(nom) < 3 then raise exception 'Donnez un nom au programme.'; end if;
  begin
    jour := (p_args ->> 2)::date;
  exception when others then
    raise exception 'Choisissez une date.';
  end;
  if p_args ->> 2 !~ '^\d{4}-\d{2}-\d{2}$' then raise exception 'Choisissez une date.'; end if;
  sem := jour - (extract(isodow from jour)::int - 1);
  if sem < private.semaine_id(-1) then
    raise exception 'Choisissez une date à partir de la semaine dernière.';
  end if;
  base := 'opt_' || left(replace(private.slugifier(nom), '-', '_'), 20) || '_' || to_char(sem, 'YYYYMMDD');
  pid := base;
  while exists (select 1 from public.programmes where id = pid) loop
    pid := base || '_' || n;
    n := n + 1;
  end loop;
  perform private.autoriser();
  insert into public.programmes (id, nom, type, horaire, date_prog, semaine, actif, ordre, eglise)
  values (pid, nom, 'optionnel', '', jour, sem, true, 50, eglise);
  return private.liste_programmes();
end $$;

create or replace function private.op_retirer_programme(p_args jsonb) returns jsonb
language plpgsql security definer set search_path = public, private as $$
begin
  perform private.session_admin();
  if not exists (select 1 from public.programmes where id = coalesce(p_args ->> 1, '')) then
    raise exception 'Programme introuvable.';
  end if;
  perform private.autoriser();
  update public.programmes set actif = false where id = p_args ->> 1;
  return private.liste_programmes();
end $$;

create or replace function private.op_ajouter_critere(p_args jsonb) returns jsonb
language plpgsql security definer set search_path = public, private as $$
declare
  lib text := btrim(coalesce(p_args ->> 1, ''));
  typ text := coalesce(p_args ->> 2, '');
  detail jsonb := p_args -> 3;
  poids numeric := coalesce((p_args ->> 4)::numeric, 1);
  jours text := '';
  elements text := '';
  j text;
  x text;
  base text;
  pid text;
  n integer := 2;
  ordre integer;
begin
  perform private.session_admin();
  if length(lib) < 3 then raise exception 'Donnez un nom au critère.'; end if;
  if typ not in ('jour', 'semaine') then raise exception 'Choisissez « chaque jour » ou « chaque semaine ».'; end if;
  if not (poids > 0 and poids <= 10) then raise exception 'Le poids doit être entre 1 et 10.'; end if;
  if typ = 'jour' then
    jours := '';
    foreach j in array private.jours() loop
      if exists (select 1 from jsonb_array_elements_text(coalesce(detail, '[]'::jsonb)) e where e = j) then
        jours := jours || case when jours = '' then '' else ',' end || j;
      end if;
    end loop;
    if jours = '' then raise exception 'Choisissez au moins un jour.'; end if;
  else
    select string_agg(btrim(e), ';' order by ord) into elements
    from jsonb_array_elements_text(coalesce(detail, '[]'::jsonb)) with ordinality t(e, ord)
    where btrim(e) <> '';
    if coalesce(elements, '') = '' then elements := lib; end if;
  end if;
  base := left(replace(private.slugifier(lib), '-', '_'), 24);
  pid := base;
  while exists (select 1 from public.parametres where id = pid) or pid = 'programmes' loop
    pid := base || '_' || n;
    n := n + 1;
  end loop;
  select coalesce(max(ordre), 0) + 1 into ordre from public.parametres;
  perform private.autoriser();
  insert into public.parametres (id, libelle, type, elements, jours_prevus, poids, actif, ordre)
  values (pid, lib, typ, coalesce(elements, ''), coalesce(jours, ''), poids, true, ordre);
  return private.op_get_reglages('[]'::jsonb);
end $$;

create or replace function private.op_modifier_critere(p_args jsonb) returns jsonb
language plpgsql security definer set search_path = public, private as $$
declare
  cid text := coalesce(p_args ->> 1, '');
  champs jsonb := coalesce(p_args -> 2, '{}'::jsonb);
  c record;
  jours text := '';
  j text;
  p numeric;
begin
  perform private.session_admin();
  select * into c from private.lire_criteres(false) where id = cid;
  if not found then raise exception 'Critère introuvable.'; end if;
  perform private.autoriser();
  if champs ? 'label' then
    if length(btrim(champs ->> 'label')) < 3 then raise exception 'Donnez un nom au critère.'; end if;
    update public.parametres set libelle = btrim(champs ->> 'label') where id = cid;
  end if;
  if champs ? 'poids' then
    p := (champs ->> 'poids')::numeric;
    if not (p > 0 and p <= 10) then raise exception 'Le poids doit être entre 1 et 10.'; end if;
    update public.parametres set poids = p where id = cid;
  end if;
  if champs ? 'actif' then
    update public.parametres set actif = private.arg_bool(champs -> 'actif') where id = cid;
  end if;
  if champs ? 'joursPrevus' then
    if c.type <> 'jour' then raise exception 'Seuls les critères quotidiens ont des jours prévus.'; end if;
    foreach j in array private.jours() loop
      if exists (select 1 from jsonb_array_elements_text(champs -> 'joursPrevus') e where e = j) then
        jours := jours || case when jours = '' then '' else ',' end || j;
      end if;
    end loop;
    if jours = '' then raise exception 'Choisissez au moins un jour.'; end if;
    update public.parametres set jours_prevus = jours where id = cid;
  end if;
  return private.op_get_reglages('[]'::jsonb);
end $$;

create or replace function private.op_leader(p_args jsonb) returns jsonb
language sql as $$
  select private.leader_detail(p_args ->> 1, private.offset_vue(p_args -> 2))
$$;

create or replace function private.op_valider_semaine(p_args jsonb) returns jsonb
language plpgsql security definer set search_path = public, private as $$
declare
  d public.disciples;
  off integer := private.offset_vue(p_args -> 2);
  sem date;
  s public.suivi;
  etat text;
begin
  perform private.session_admin();
  d := private.trouver_disciple(p_args ->> 1);
  if d.id is null then raise exception 'Disciple introuvable.'; end if;
  sem := private.semaine_id(off);
  s := private.assurer_suivi(d, sem);
  etat := case when s.validation = 'Corrigé' then 'Corrigé' else 'Validé' end;
  perform private.recalculer(d, sem, jsonb_build_object(
    'validation', etat, 'date_validation', true, 'commentaire', left(coalesce(p_args ->> 3, ''), 500)
  ));
  return private.leader_detail(d.id, off);
end $$;

create or replace function private.op_corriger(p_args jsonb) returns jsonb
language plpgsql security definer set search_path = public, private as $$
declare
  d public.disciples;
  off integer := private.offset_vue(p_args -> 2);
  cible jsonb := coalesce(p_args -> 3, '{}'::jsonb);
  sem date;
  s public.suivi;
  c record;
  col text;
  ancien boolean;
  valeur boolean := private.arg_bool(cible -> 'valeur');
  lib text;
  prog jsonb;
  pr jsonb;
  present boolean;
  alheure boolean;
begin
  perform private.session_admin();
  d := private.trouver_disciple(p_args ->> 1);
  if d.id is null then raise exception 'Disciple introuvable.'; end if;
  sem := private.semaine_id(off);
  s := private.assurer_suivi(d, sem);
  if cible ->> 'type' in ('jour', 'semaine') then
    select * into c from private.lire_criteres(true) where id = cible ->> 'critere' and type = cible ->> 'type';
    if not found then raise exception 'Ce critère n''existe plus. Rechargez la page.'; end if;
    if cible ->> 'type' = 'jour' then
      col := c.id || '_' || (cible ->> 'element');
      if array_position(private.jours(), cible ->> 'element') is null then raise exception 'Case inconnue.'; end if;
      lib := c.libelle || ' (' || (cible ->> 'element') || ')';
    else
      if trunc(coalesce((cible ->> 'element')::numeric, -1)) < 0
         or trunc((cible ->> 'element')::numeric) >= cardinality(c.elements) then
        raise exception 'Case inconnue.';
      end if;
      col := c.id || '_' || (trunc((cible ->> 'element')::numeric)::int + 1);
      lib := c.elements[trunc((cible ->> 'element')::numeric)::int + 1];
    end if;
    ancien := private.case_vraie(s.cases, col);
    if ancien is distinct from valeur then
      perform private.autoriser();
      update public.suivi set cases = cases || jsonb_build_object(col, valeur) where cle = s.cle;
      insert into public.corrections (disciple_id, user_id, semaine, critere, ancienne_valeur, nouvelle_valeur)
      values (d.id, d.user_id, sem, lib, case when ancien then 'Oui' else 'Non' end, case when valeur then 'Oui' else 'Non' end);
      perform private.recalculer(d, sem, jsonb_build_object('validation', 'Corrigé', 'date_validation', true));
    end if;
  elsif cible ->> 'type' in ('present', 'alHeure') then
    select value into prog from jsonb_array_elements(private.programmes_semaine(sem, private.eglise_de(d)))
     where value ->> 'id' = cible ->> 'element' limit 1;
    if prog is null then raise exception 'Programme inconnu pour cette semaine.'; end if;
    pr := private.presences_map(d.id, sem) -> (prog ->> 'id');
    if cible ->> 'type' = 'present' then
      ancien := coalesce((pr ->> 'present')::boolean, false);
      present := valeur;
      alheure := valeur and coalesce((pr ->> 'alHeure')::boolean, false);
      lib := (prog ->> 'nom') || ' · présent';
    else
      ancien := coalesce((pr ->> 'alHeure')::boolean, false);
      present := valeur or coalesce((pr ->> 'present')::boolean, false);
      alheure := valeur;
      lib := (prog ->> 'nom') || ' · à l''heure';
    end if;
    if ancien is distinct from valeur then
      perform private.ecrire_presence(d, sem, prog ->> 'id', present, present and alheure);
      insert into public.corrections (disciple_id, user_id, semaine, critere, ancienne_valeur, nouvelle_valeur)
      values (d.id, d.user_id, sem, lib, case when ancien then 'Oui' else 'Non' end, case when valeur then 'Oui' else 'Non' end);
      perform private.recalculer(d, sem, jsonb_build_object('validation', 'Corrigé', 'date_validation', true));
    end if;
  else
    raise exception 'Type de case inconnu.';
  end if;
  return private.leader_detail(d.id, off);
end $$;

create or replace function private.op_prolonger(p_args jsonb) returns jsonb
language plpgsql security definer set search_path = public, private as $$
declare
  d public.disciples;
  n integer;
  base date;
begin
  perform private.session_admin();
  d := private.trouver_disciple(p_args ->> 1);
  if d.id is null or d.statut <> 'Période d''essai' then
    raise exception 'Ce disciple n''est pas en période d''essai.';
  end if;
  n := (private.reglages()).semaines_essai;
  base := coalesce(d.fin_essai, private.semaine_id(1));
  if base < private.semaine_id(0) then base := private.semaine_id(0); end if;
  base := base + n * 7;
  perform private.autoriser();
  update public.disciples set fin_essai = base where id = d.id;
  perform private.journaliser(d.id, d.user_id, d.prenom, d.statut, d.statut, 'Superviseur',
    'Essai prolongé de ' || n || ' semaines (bilan le ' || to_char(base, 'YYYY-MM-DD') || ')');
  return private.leader_detail(d.id, 0);
end $$;

create or replace function private.op_changer_statut(p_args jsonb) returns jsonb
language plpgsql security definer set search_path = public, private as $$
declare
  d public.disciples;
  nouveau text := coalesce(p_args ->> 2, '');
  motif text := btrim(coalesce(p_args ->> 3, ''));
  ancien text;
begin
  perform private.session_admin();
  d := private.trouver_disciple(p_args ->> 1);
  if d.id is null then raise exception 'Disciple introuvable.'; end if;
  if not (nouveau = any (private.transitions(d.statut))) then
    raise exception 'Passage de « % » à « % » non autorisé.', d.statut, nouveau;
  end if;
  if nouveau = 'Retiré' and motif = '' then raise exception 'Indiquez le motif du retrait.'; end if;
  ancien := d.statut;
  if ancien = 'Période d''essai' and nouveau = 'Disciple actif' and motif = '' then
    motif := 'Confirmé Disciple à la fin de l''essai';
  end if;
  if ancien = 'Retiré' and nouveau = 'Disciple actif' and motif = '' then
    motif := 'Réintégration';
  end if;
  d := private.changer_statut(d, nouveau, 'Superviseur', motif);
  if ancien = 'Période d''essai' and nouveau = 'Disciple actif' then
    perform private.autoriser();
    update public.disciples set date_confirmation = now() where id = d.id;
  end if;
  return private.leader_detail(d.id, 0);
end $$;

create or replace function private.op_note(p_args jsonb) returns jsonb
language plpgsql security definer set search_path = public, private as $$
declare d public.disciples;
begin
  perform private.session_admin();
  d := private.trouver_disciple(p_args ->> 1);
  if d.id is null then raise exception 'Disciple introuvable.'; end if;
  perform private.autoriser();
  update public.disciples set note_superviseur = left(coalesce(p_args ->> 2, ''), 1000) where id = d.id;
  return 'true'::jsonb;
end $$;

create or replace function private.code_provisoire() returns text
language plpgsql volatile as $$
declare b bytea := extensions.gen_random_bytes(2);
begin
  return lpad((mod(get_byte(b, 0) * 256 + get_byte(b, 1), 10000))::text, 4, '0');
end $$;

create or replace function private.op_reset_pin(p_args jsonb) returns jsonb
language plpgsql security definer set search_path = public, private, extensions as $$
declare
  d public.disciples;
  code text := private.code_provisoire();
  salt text := gen_random_uuid()::text;
begin
  perform private.session_admin();
  d := private.trouver_disciple(p_args ->> 1);
  if d.id is null then raise exception 'Disciple introuvable.'; end if;
  perform private.autoriser();
  update public.disciples
     set pin_hash = private.hacher_pin(code, salt), pin_salt = salt, revoque_avant = clock_timestamp()
   where id = d.id;
  perform private.effacer_echecs('tel_' || private.telephone_cm(d.telephone));
  perform private.couper_sessions(d.user_id);
  return jsonb_build_object('name', private.nom_affiche(d), 'code', code);
end $$;

create or replace function private.op_recap(p_args jsonb) returns jsonb
language plpgsql security definer set search_path = public, private as $$
declare
  data jsonb := private.dashboard(private.offset_vue(p_args -> 1));
  lignes text[] := array[]::text[];
  r jsonb;
  i integer := 0;
  marque text;
  past text;
begin
  lignes := lignes || ('*Suivi des disciples – ' || (data ->> 'label') ||
    case when (data ->> 'enCours')::boolean then ' (en cours, jour ' || (data ->> 'joursEcoules') || '/7)' else '' end || '*')::text;
  lignes := lignes || ''::text;
  lignes := lignes || ('📊 Moyenne' || case when (data ->> 'enCours')::boolean then ' jusqu''ici' else '' end || ' : *' || (data ->> 'average') || ' %*')::text;
  if not (data ->> 'enCours')::boolean then
    lignes := lignes || ('🟢 ' || (data ->> 'vert') || ' (≥ ' || (data ->> 'seuilActif') || ' %)   🟠 ' || (data ->> 'orange') || '   🔴 ' || (data ->> 'rouge') || ' (< ' || (data ->> 'seuilCritique') || ' %)')::text;
  end if;
  lignes := lignes || ''::text;
  for r in select value from jsonb_array_elements(data -> 'rows') loop
    if i < 3 and coalesce((r ->> 'percent')::int, 0) > 0 then
      marque := (array['🥇','🥈','🥉'])[i + 1];
    else
      past := case
        when not (r ->> 'rempli')::boolean then '⚪'
        when r ->> 'zone' = 'vert' then '🟢'
        when r ->> 'zone' = 'orange' then '🟠'
        when r ->> 'zone' = 'rouge' then '🔴'
        when r ->> 'zone' = 'encours' then '⏳'
        else '⚪' end;
      marque := past;
    end if;
    lignes := lignes || (marque || ' ' || (r ->> 'name') || ' : ' ||
      case when (r ->> 'rempli')::boolean then (r ->> 'percent') || ' %' else 'non rempli' end ||
      case when r ->> 'statut' = 'Période d''essai' then ' (essai)' else '' end)::text;
    i := i + 1;
  end loop;
  lignes := lignes || ''::text;
  lignes := lignes || '« Ne nous lassons pas de faire le bien. » Galates 6:9'::text;
  return to_jsonb(array_to_string(lignes, E'\n'));
end $$;

create or replace function private.op_recap_groupe(p_args jsonb) returns jsonb
language plpgsql security definer set search_path = public, private as $$
declare
  data jsonb := private.dashboard(private.offset_vue(p_args -> 1));
  versets text[] := array[
    '« Ne nous lassons pas de faire le bien ; car nous moissonnerons au temps convenable, si nous ne nous relâchons pas. » Galates 6:9',
    '« Priez sans cesse. » 1 Thessaloniciens 5:17',
    '« Ta parole est une lampe à mes pieds, et une lumière sur mon sentier. » Psaume 119:105',
    '« Cherchez premièrement le royaume et la justice de Dieu. » Matthieu 6:33',
    '« Soyez fermes, inébranlables, travaillant de mieux en mieux à l''œuvre du Seigneur. » 1 Corinthiens 15:58',
    '« Je puis tout par celui qui me fortifie. » Philippiens 4:13'
  ];
  notes integer;
  somme integer := 0;
  i integer;
  ch text;
  verset text;
  lignes text[] := array[]::text[];
begin
  select count(*) into notes from jsonb_array_elements(data -> 'rows') r where (r ->> 'rempli')::boolean;
  for i in 1..length(data ->> 'label') loop
    ch := substr(data ->> 'label', i, 1);
    somme := somme + ascii(ch);
  end loop;
  verset := versets[(abs(somme) % cardinality(versets)) + 1];
  lignes := lignes || ('*Notre semaine ensemble – ' || (data ->> 'label') || case when (data ->> 'enCours')::boolean then ' (en cours)' else '' end || '*')::text;
  lignes := lignes || ''::text;
  lignes := lignes || ('📊 Moyenne du groupe' || case when (data ->> 'enCours')::boolean then ' jusqu''ici' else '' end || ' : *' || (data ->> 'average') || ' %*')::text;
  lignes := lignes || ('👥 ' || notes || ' disciple' || case when notes > 1 then 's ont' else ' a' end || ' rempli son suivi')::text;
  if not (data ->> 'enCours')::boolean then
    lignes := lignes || ('🟢 ' || (data ->> 'vert') || ' en zone verte (≥ ' || (data ->> 'seuilActif') || ' %)')::text;
    lignes := lignes || ('🟠 ' || (data ->> 'orange') || ' en zone orange')::text;
    lignes := lignes || ('🔴 ' || (data ->> 'rouge') || ' en zone rouge (< ' || (data ->> 'seuilCritique') || ' %)')::text;
  end if;
  lignes := lignes || ''::text;
  lignes := lignes || verset;
  lignes := lignes || ''::text;
  lignes := lignes || 'Courage à chacun, on avance ensemble 🙏'::text;
  return to_jsonb(array_to_string(lignes, E'\n'));
end $$;

-- ---------------------------------------------------------------------------
-- Protections des écritures directes (en plus des RPC).
-- discipolat.via_appel = on uniquement dans les fonctions qui ont déjà
-- vérifié auth.uid() ou est_admin(). PostgREST ne peut pas poser ce réglage.
-- ---------------------------------------------------------------------------

create or replace function private.proteger_disciple() returns trigger
language plpgsql security definer set search_path = public, private as $$
begin
  if private.via_appel() then return new; end if;
  if tg_op = 'INSERT' then
    raise exception 'Accès refusé.';
  end if;
  new.id := old.id;
  new.user_id := old.user_id;
  new.prenom := old.prenom;
  new.nom := old.nom;
  new.telephone := old.telephone;
  new.statut := old.statut;
  new.date_inscription := old.date_inscription;
  new.date_validation := old.date_validation;
  new.fin_essai := old.fin_essai;
  new.date_confirmation := old.date_confirmation;
  new.date_dernier_statut := old.date_dernier_statut;
  new.pin_hash := old.pin_hash;
  new.pin_salt := old.pin_salt;
  new.note_superviseur := old.note_superviseur;
  new.revoque_avant := old.revoque_avant;
  return new;
end $$;

create or replace function private.nettoyer_cases_futures(p_cases jsonb, p_semaine date) returns jsonb
language plpgsql stable as $$
declare
  k text;
  v jsonb;
  out jsonb := '{}'::jsonb;
  suffix text;
  idx integer;
begin
  if p_semaine is distinct from private.semaine_id(0) then return coalesce(p_cases, '{}'::jsonb); end if;
  for k, v in select * from jsonb_each(coalesce(p_cases, '{}'::jsonb)) loop
    suffix := substring(k from '_(Lun|Mar|Mer|Jeu|Ven|Sam|Dim)$');
    idx := array_position(private.jours(), suffix);
    if idx is not null and idx - 1 > private.jour_courant() then
      out := out || jsonb_build_object(k, false);
    else
      out := out || jsonb_build_object(k, v);
    end if;
  end loop;
  return out;
end $$;

create or replace function private.proteger_suivi() returns trigger
language plpgsql security definer set search_path = public, private as $$
declare
  d public.disciples;
  en_cours boolean;
  calc jsonb;
begin
  if private.via_appel() then return new; end if;
  select * into d from public.disciples where user_id = auth.uid();
  if not found then raise exception 'Accès refusé.'; end if;
  if tg_op = 'UPDATE' then
    if old.validation in ('Validé', 'Corrigé') then
      raise exception 'Le superviseur a déjà validé cette semaine. Elle ne peut plus être modifiée.';
    end if;
    new.cle := old.cle;
    new.semaine := old.semaine;
    new.disciple_id := old.disciple_id;
    new.user_id := old.user_id;
    new.prenom := old.prenom;
    new.commentaire_superviseur := old.commentaire_superviseur;
    new.date_validation := old.date_validation;
  else
    new.disciple_id := d.id;
    new.user_id := d.user_id;
    new.prenom := d.prenom;
    new.cle := to_char(new.semaine, 'YYYY-MM-DD') || '_' || d.id;
    new.commentaire_superviseur := '';
    new.date_validation := null;
  end if;
  if new.semaine > private.semaine_id(0) or new.semaine < private.semaine_id(-1) then
    raise exception 'Cette semaine ne peut plus être modifiée.';
  end if;
  new.validation := 'À valider';
  new.cases := private.nettoyer_cases_futures(new.cases, new.semaine);
  en_cours := not private.semaine_cloturee(new.semaine);
  calc := private.calculer_score(
    new.cases,
    private.presences_map(d.id, new.semaine),
    private.absences_map(d.id, new.semaine),
    private.programmes_semaine(new.semaine, private.eglise_de(d)),
    en_cours,
    private.jour_courant()
  );
  new.score := (calc ->> 'score')::int;
  new.detail_score := private.detail_texte(calc -> 'detail');
  new.cloture := not en_cours;
  new.derniere_maj := now();
  return new;
end $$;

create or replace function private.proteger_presence() returns trigger
language plpgsql security definer set search_path = public, private as $$
declare
  d public.disciples;
  progs jsonb;
  prog jsonb;
begin
  if private.via_appel() then return new; end if;
  select * into d from public.disciples where user_id = auth.uid();
  if not found then raise exception 'Accès refusé.'; end if;
  if tg_op = 'UPDATE' then
    new.cle := old.cle;
    new.semaine := old.semaine;
    new.disciple_id := old.disciple_id;
    new.user_id := old.user_id;
    new.programme_id := old.programme_id;
    new.prenom := old.prenom;
  else
    new.disciple_id := d.id;
    new.user_id := d.user_id;
    new.prenom := d.prenom;
    new.cle := to_char(new.semaine, 'YYYY-MM-DD') || '_' || d.id || '_' || new.programme_id;
  end if;
  if exists (
    select 1 from public.suivi
    where disciple_id = d.id and semaine = new.semaine and validation in ('Validé', 'Corrigé')
  ) then
    raise exception 'Le superviseur a déjà validé cette semaine. Elle ne peut plus être modifiée.';
  end if;
  if new.semaine > private.semaine_id(0) or new.semaine < private.semaine_id(-1) then
    raise exception 'Cette semaine ne peut plus être modifiée.';
  end if;
  progs := private.programmes_semaine(new.semaine, private.eglise_de(d));
  select value into prog from jsonb_array_elements(progs) where value ->> 'id' = new.programme_id limit 1;
  if prog is null then raise exception 'Ce programme n''existe pas pour cette semaine.'; end if;
  if new.present and new.semaine = private.semaine_id(0) and (prog ->> 'jour')::int > private.jour_courant() then
    raise exception 'Ce programme n''a pas encore eu lieu.';
  end if;
  if not new.present then new.al_heure := false; end if;
  new.derniere_maj := now();
  return new;
end $$;

create or replace function private.recalc_direct() returns trigger
language plpgsql security definer set search_path = public, private as $$
declare d public.disciples;
begin
  if private.via_appel() then return null; end if;
  select * into d from public.disciples where id = new.disciple_id;
  if found then
    perform private.recalculer(d, new.semaine, jsonb_build_object('validation', 'À valider'));
  end if;
  return null;
end $$;

create or replace function private.proteger_absence() returns trigger
language plpgsql security definer set search_path = public, private as $$
declare d public.disciples;
begin
  if private.via_appel() then return new; end if;
  select * into d from public.disciples where user_id = auth.uid();
  if not found then raise exception 'Accès refusé.'; end if;
  if tg_op = 'INSERT' then
    new.disciple_id := d.id;
    new.user_id := d.user_id;
    new.prenom := d.prenom;
    new.etat := 'En attente';
    new.date_decision := null;
    if new.id is null or btrim(new.id) = '' then
      new.id := substr(replace(gen_random_uuid()::text, '-', ''), 1, 12);
    end if;
  else
    if old.etat <> 'En attente' or new.etat <> 'Annulée' then
      raise exception 'Accès refusé.';
    end if;
    new.id := old.id;
    new.disciple_id := old.disciple_id;
    new.user_id := old.user_id;
    new.semaine := old.semaine;
    new.critere := old.critere;
    new.element := old.element;
    new.date_decision := now();
  end if;
  if new.semaine > private.semaine_id(0) or new.semaine < private.semaine_id(-1) then
    raise exception 'Cette semaine ne peut plus être modifiée.';
  end if;
  if exists (
    select 1 from public.suivi
    where disciple_id = d.id and semaine = new.semaine and validation in ('Validé', 'Corrigé')
  ) then
    raise exception 'Le superviseur a déjà validé cette semaine. Elle ne peut plus être modifiée.';
  end if;
  return new;
end $$;

drop trigger if exists disciples_proteger on public.disciples;
create trigger disciples_proteger before insert or update on public.disciples
  for each row execute function private.proteger_disciple();

drop trigger if exists suivi_proteger on public.suivi;
create trigger suivi_proteger before insert or update on public.suivi
  for each row execute function private.proteger_suivi();

drop trigger if exists presences_proteger on public.presences;
create trigger presences_proteger before insert or update on public.presences
  for each row execute function private.proteger_presence();

drop trigger if exists presences_recalc on public.presences;
create trigger presences_recalc after insert or update on public.presences
  for each row execute function private.recalc_direct();

drop trigger if exists absences_proteger on public.absences;
create trigger absences_proteger before insert or update on public.absences
  for each row execute function private.proteger_absence();

drop trigger if exists absences_recalc on public.absences;
create trigger absences_recalc after insert or update on public.absences
  for each row execute function private.recalc_direct();

-- ---------------------------------------------------------------------------
-- RLS
-- Un disciple lit ses lignes. Il écrit sa fiche, son suivi, ses présences
-- et ses absences : les triggers refusent le statut, le code, la validation,
-- la note et les lignes des autres. Le superviseur lit tout via est_admin().
-- Ses actions (statuts, codes, validation, réglages) passent par appel(),
-- qui vérifie est_admin() avant d'écrire. anon n'a aucun droit sur les tables.
-- ---------------------------------------------------------------------------

alter table public.disciples enable row level security;
alter table public.suivi enable row level security;
alter table public.presences enable row level security;
alter table public.programmes enable row level security;
alter table public.parametres enable row level security;
alter table public.reglages enable row level security;
alter table public.absences enable row level security;
alter table public.historique_statuts enable row level security;
alter table public.corrections enable row level security;

create policy disciples_lire on public.disciples for select to authenticated
  using (user_id = auth.uid() or public.est_admin());
create policy disciples_maj on public.disciples for update to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());

create policy suivi_lire on public.suivi for select to authenticated
  using (user_id = auth.uid() or public.est_admin());
create policy suivi_creer on public.suivi for insert to authenticated
  with check (user_id = auth.uid());
create policy suivi_maj on public.suivi for update to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());

create policy presences_lire on public.presences for select to authenticated
  using (user_id = auth.uid() or public.est_admin());
create policy presences_creer on public.presences for insert to authenticated
  with check (user_id = auth.uid());
create policy presences_maj on public.presences for update to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());

create policy absences_lire on public.absences for select to authenticated
  using (user_id = auth.uid() or public.est_admin());
create policy absences_creer on public.absences for insert to authenticated
  with check (user_id = auth.uid());
create policy absences_maj on public.absences for update to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());

create policy historique_lire on public.historique_statuts for select to authenticated
  using (user_id = auth.uid() or public.est_admin());
create policy corrections_lire on public.corrections for select to authenticated
  using (user_id = auth.uid() or public.est_admin());

create policy programmes_lire on public.programmes for select to authenticated using (true);
create policy parametres_lire on public.parametres for select to authenticated using (true);
create policy reglages_lire on public.reglages for select to authenticated using (true);

-- ---------------------------------------------------------------------------
-- Point d'entrée de la page (anon ou authenticated, clé anon seulement)
-- ---------------------------------------------------------------------------

create or replace function public.appel(fn text, args jsonb default '[]'::jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public, private, extensions
as $$
declare
  a jsonb := coalesce(args, '[]'::jsonb);
  result jsonb;
begin
  if a is null or jsonb_typeof(a) <> 'array' then a := '[]'::jsonb; end if;
  result := case fn
    when 'preparerInscription' then private.op_preparer_inscription(a)
    when 'ouvrirSession' then private.op_ouvrir_session(a)
    when 'connexionTelephone' then private.op_connexion(a)
    when 'loginOrRegister' then private.op_login_admin(a)
    when 'getMonStatut' then private.op_get_mon_statut(a)
    when 'getProgrammesEglise' then private.op_get_programmes_eglise(a)
    when 'getMaFiche' then private.op_get_ma_fiche(a)
    when 'enregistrerFiche' then private.op_enregistrer_fiche(a)
    when 'getMyWeek' then private.op_get_my_week(a)
    when 'getMyHistory' then private.op_get_my_history(a)
    when 'setCritereJour' then private.op_set_critere_jour(a)
    when 'setCritereSemaine' then private.op_set_critere_semaine(a)
    when 'setPresence' then private.op_set_presence(a)
    when 'declarerAbsence' then private.op_declarer_absence(a)
    when 'annulerAbsence' then private.op_annuler_absence(a)
    when 'setAutres' then private.op_set_autres(a)
    when 'getAdminDashboard' then private.op_admin_dashboard(a)
    when 'getInscriptionsEnAttente' then private.op_inscriptions(a)
    when 'validerInscription' then private.op_valider_inscription(a)
    when 'getAbsencesEnAttente' then private.op_absences(a)
    when 'deciderAbsence' then private.op_decider_absence(a)
    when 'getReglages' then private.op_get_reglages(a)
    when 'setReglages' then private.op_set_reglages(a)
    when 'ajouterProgrammeEglise' then private.op_ajouter_programme_eglise(a)
    when 'ajouterProgrammeOptionnel' then private.op_ajouter_programme_optionnel(a)
    when 'retirerProgramme' then private.op_retirer_programme(a)
    when 'ajouterCritere' then private.op_ajouter_critere(a)
    when 'modifierCritere' then private.op_modifier_critere(a)
    when 'getLeaderDetail' then private.op_leader(a)
    when 'validerSemaine' then private.op_valider_semaine(a)
    when 'corrigerCase' then private.op_corriger(a)
    when 'prolongerEssai' then private.op_prolonger(a)
    when 'changerStatutManuel' then private.op_changer_statut(a)
    when 'setNoteSuperviseur' then private.op_note(a)
    when 'resetPin' then private.op_reset_pin(a)
    when 'generateRecap' then private.op_recap(a)
    when 'generateRecapGroupe' then private.op_recap_groupe(a)
    else null
  end;
  if result is null and fn is distinct from 'getProgrammesEglise' then
    -- getProgrammesEglise peut renvoyer un tableau, jamais null (coalesce).
    if fn is null or result is null then
      if fn not in (
        'preparerInscription','ouvrirSession','connexionTelephone','loginOrRegister','getMonStatut',
        'getProgrammesEglise','getMaFiche','enregistrerFiche','getMyWeek','getMyHistory','setCritereJour',
        'setCritereSemaine','setPresence','declarerAbsence','annulerAbsence','setAutres','getAdminDashboard',
        'getInscriptionsEnAttente','validerInscription','getAbsencesEnAttente','deciderAbsence','getReglages',
        'setReglages','ajouterProgrammeEglise','ajouterProgrammeOptionnel','retirerProgramme','ajouterCritere',
        'modifierCritere','getLeaderDetail','validerSemaine','corrigerCase','prolongerEssai','changerStatutManuel',
        'setNoteSuperviseur','resetPin','generateRecap','generateRecapGroupe'
      ) then
        raise exception 'Action inconnue.';
      end if;
    end if;
  end if;
  return jsonb_build_object('ok', true, 'result', result);
exception when others then
  return jsonb_build_object('ok', false, 'error', sqlerrm);
end $$;

-- Clé de l'adresse …?espace= . À lancer dans l'éditeur SQL, pas depuis la page.
create or replace function public.definir_cle_superviseur(nouvelle_cle text) returns void
language plpgsql
security invoker
set search_path = private
as $$
begin
  if current_user not in ('postgres', 'supabase_admin') then
    raise exception 'Cette clé se définit dans l''éditeur SQL Supabase, pas depuis l''application.';
  end if;
  if nouvelle_cle is null or length(btrim(nouvelle_cle)) < 8 then
    raise exception 'Choisissez une clé d''au moins 8 caractères.';
  end if;
  insert into private.secrets as s (cle, valeur) values ('CleSuperviseur', btrim(nouvelle_cle))
  on conflict (cle) do update set valeur = excluded.valeur;
end $$;

revoke all on all tables in schema public from public, anon, authenticated;
revoke all on all sequences in schema public from public, anon, authenticated;
revoke all on all tables in schema private from public, anon, authenticated;
revoke all on schema private from public, anon, authenticated;
revoke all on all functions in schema private from public, anon, authenticated;
revoke all on function public.appel(text, jsonb) from public;
revoke all on function public.est_admin() from public;
revoke all on function public.definir_cle_superviseur(text) from public, anon, authenticated;

grant usage on schema public to anon, authenticated;
grant execute on function public.appel(text, jsonb) to anon, authenticated;
grant execute on function public.est_admin() to anon, authenticated;

grant select (
  id, user_id, prenom, nom, telephone, statut, date_inscription, date_validation, fin_essai,
  date_confirmation, date_dernier_statut, eglise, baptise, formations, famille_impact, famille_disciples, star
) on public.disciples to authenticated;
grant update (eglise, baptise, formations, famille_impact, famille_disciples, star) on public.disciples to authenticated;

grant select on public.suivi, public.presences, public.absences, public.historique_statuts,
  public.corrections, public.programmes, public.parametres, public.reglages to authenticated;
grant insert (semaine, cases, autres_enseignements, autres_programmes) on public.suivi to authenticated;
grant update (cases, autres_enseignements, autres_programmes, derniere_maj) on public.suivi to authenticated;
grant insert (semaine, programme_id, present, al_heure) on public.presences to authenticated;
grant update (present, al_heure, derniere_maj) on public.presences to authenticated;
grant insert (semaine, critere, element, libelle, motif, precision_motif) on public.absences to authenticated;
grant update (etat, date_decision) on public.absences to authenticated;

-- Les triggers doivent pouvoir être déclenchés par le rôle de la requête.
grant usage on schema private to authenticated;
grant execute on function private.proteger_disciple() to authenticated;
grant execute on function private.proteger_suivi() to authenticated;
grant execute on function private.proteger_presence() to authenticated;
grant execute on function private.recalc_direct() to authenticated;
grant execute on function private.proteger_absence() to authenticated;

do $$
begin
  if exists (select 1 from pg_roles where rolname = 'supabase_auth_admin') then
    grant usage on schema private to supabase_auth_admin;
    grant execute on function private.avant_compte() to supabase_auth_admin;
    grant execute on function private.apres_compte() to supabase_auth_admin;
  end if;
end $$;

comment on function public.est_admin() is
  'Vrai si le compte connecté est le superviseur (private.superviseurs).';
comment on function public.appel(text, jsonb) is
  'Point d''entrée de la page. Le premier argument des anciennes fonctions (jeton) est ignoré : la session est auth.uid().';
comment on table public.disciples is
  'Onglet Disciples. Pas de colonne Jeton : la session est Supabase Auth.';
