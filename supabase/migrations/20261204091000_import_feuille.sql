-- Import des lignes du classeur. À lancer après 20261203230000_discipolat.sql.
-- Le script scripts/importer-feuille.mjs crée d'abord les comptes Auth, puis appelle
-- public.importer_feuille. Réservé au secret de service (ou à postgres dans l'éditeur).
-- Les hash de code sont copiés tels quels. La colonne Jeton n'est pas reprise.

create or replace function private.avant_compte() returns trigger
language plpgsql security definer set search_path = private, public as $$
declare
  pend private.inscriptions;
begin
  if new.email is null or new.email not like '%@auth.discipolat.invalid' then
    return new;
  end if;
  new.email_confirmed_at := coalesce(new.email_confirmed_at, now());
  -- Compte créé par l'import : pas de nonce, pas de fiche. La ligne disciple arrive ensuite.
  if coalesce(new.raw_user_meta_data ->> 'discipolat_import', '') = '1' then
    return new;
  end if;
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
begin
  if new.email is null or new.email not like '%@auth.discipolat.invalid' then
    return new;
  end if;
  if coalesce(new.raw_user_meta_data ->> 'discipolat_import', '') = '1' then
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

create or replace function private.importer_ts(p text) returns timestamptz
language plpgsql immutable as $$
declare
  s text := btrim(coalesce(p, ''));
  m text[];
begin
  if s = '' then return null; end if;
  s := regexp_replace(s, '^''+', '');
  if s ~ '^\d{4}-\d{2}-\d{2}' then
    return replace(s, 'T', ' ')::timestamp at time zone 'Africa/Douala';
  end if;
  m := regexp_match(s, '^(\d{1,2})/(\d{1,2})/(\d{4})(?:[ T](\d{1,2}):(\d{2})(?::(\d{2}))?)?');
  if m is null then
    raise exception 'Date illisible.';
  end if;
  return make_timestamp(
    m[3]::int, m[2]::int, m[1]::int,
    coalesce(m[4], '0')::int, coalesce(m[5], '0')::int, coalesce(m[6], '0')::numeric
  ) at time zone 'Africa/Douala';
end $$;

create or replace function private.importer_date(p text) returns date
language plpgsql immutable as $$
declare t timestamptz := private.importer_ts(p);
begin
  if t is null then return null; end if;
  return (t at time zone 'Africa/Douala')::date;
end $$;

create or replace function private.importer_bool(p text) returns boolean
language sql immutable as $$
  select lower(btrim(coalesce(p, ''))) in ('true', '1', 'oui', 'vrai')
$$;

-- Adresse technique du compte. Un numéro hors du format camerounais
-- (9 chiffres commençant par 6) reste tel quel : l'adresse utilise alors tous ses chiffres.
create or replace function private.email_import(p_telephone text, p_id text) returns text
language plpgsql immutable as $$
declare
  tel text := private.telephone_cm(p_telephone);
  local text;
begin
  if tel <> '' then return private.email_disciple(tel); end if;
  local := nullif(private.chiffres(p_telephone), '');
  if local is null then
    local := nullif(regexp_replace(lower(coalesce(p_id, '')), '[^a-z0-9]', '', 'g'), '');
  end if;
  if local is null then
    raise exception 'Numéro vide.';
  end if;
  return 'd' || local || '@auth.discipolat.invalid';
end $$;

-- Deux fiches, un même numéro : chacune a son compte (user_id est unique).
-- La fiche qui n'est pas « Non retenu » garde l'adresse du numéro.
create or replace function private.email_dans_lot(p_disciples jsonb, p_id text) returns text
language plpgsql stable as $$
declare
  base text;
  owner_id text;
  slug text;
begin
  select private.email_import(value ->> 'telephone', value ->> 'id') into base
  from jsonb_array_elements(coalesce(p_disciples, '[]'::jsonb))
  where value ->> 'id' = p_id
  limit 1;
  if base is null then
    raise exception 'Disciple absent du lot.';
  end if;
  select value ->> 'id' into owner_id
  from jsonb_array_elements(coalesce(p_disciples, '[]'::jsonb))
  where private.email_import(value ->> 'telephone', value ->> 'id') = base
  order by (coalesce(value ->> 'statut', '') = 'Non retenu'), value ->> 'id'
  limit 1;
  if owner_id is not distinct from p_id then
    return base;
  end if;
  slug := regexp_replace(lower(coalesce(p_id, '')), '[^a-z0-9]', '', 'g');
  if slug = '' then
    raise exception 'Numéro en double sans identifiant.';
  end if;
  return regexp_replace(base, '@', '.' || slug || '@');
end $$;

create or replace function public.importer_feuille(p jsonb) returns jsonb
language plpgsql
security definer
set search_path = public, private, extensions
as $$
declare
  e jsonb;
  uid uuid;
  tel text;
  affiche text;
  sem date;
  n_disciples integer := 0;
  n_suivi integer := 0;
  n_presences integer := 0;
  n_programmes integer := 0;
  n_parametres integer := 0;
  n_reglages integer := 0;
  n_secrets integer := 0;
  n_absences integer := 0;
  n_historique integer := 0;
  n_corrections integer := 0;
  ids text[];
  prog_ids text[];
  param_ids text[];
begin
  if coalesce(auth.jwt() ->> 'role', current_setting('request.jwt.claim.role', true), '') <> 'service_role'
     and session_user not in ('postgres', 'supabase_admin') then
    raise exception 'Import réservé au secret SUPABASE_SERVICE_ROLE.';
  end if;
  if p is null or jsonb_typeof(p) <> 'object' then
    raise exception 'Import vide.';
  end if;
  perform private.autoriser();

  for e in select value from jsonb_array_elements(coalesce(p -> 'disciples', '[]'::jsonb)) loop
    if btrim(coalesce(e ->> 'id', '')) = '' then
      raise exception 'Un disciple n''a pas d''identifiant.';
    end if;
    if btrim(coalesce(e ->> 'pinHash', '')) = '' or btrim(coalesce(e ->> 'pinSalt', '')) = '' then
      raise exception 'Code manquant pour %.', e ->> 'id';
    end if;
    tel := private.telephone_cm(e ->> 'telephone');
    affiche := btrim(regexp_replace(coalesce(e ->> 'telephone', ''), '^''+', ''));
    if tel <> '' then affiche := private.formater_tel(tel); end if;
    if affiche = '' then
      raise exception 'Numéro vide pour %.', e ->> 'id';
    end if;
    select d.user_id into uid from public.disciples d where d.id = e ->> 'id';
    if uid is null then
      select u.id into uid from auth.users u
       where lower(u.email) = lower(private.email_dans_lot(coalesce(p -> 'disciples', '[]'::jsonb), e ->> 'id'));
    end if;
    if uid is null then
      raise exception 'Compte de connexion manquant pour %.', e ->> 'id';
    end if;
    insert into public.disciples (
      id, user_id, prenom, nom, telephone, statut, date_inscription, date_validation, fin_essai,
      date_confirmation, date_dernier_statut, pin_hash, pin_salt, note_superviseur,
      eglise, baptise, formations, famille_impact, famille_disciples, star
    ) values (
      e ->> 'id', uid,
      btrim(coalesce(e ->> 'prenom', '')), btrim(coalesce(e ->> 'nom', '')),
      affiche, e ->> 'statut',
      coalesce(private.importer_ts(e ->> 'dateInscription'), now()),
      private.importer_ts(e ->> 'dateValidation'),
      private.importer_date(e ->> 'finEssai'),
      private.importer_ts(e ->> 'dateConfirmation'),
      coalesce(private.importer_ts(e ->> 'dateDernierStatut'), now()),
      e ->> 'pinHash', e ->> 'pinSalt',
      coalesce(e ->> 'note', ''),
      coalesce(e ->> 'eglise', ''), coalesce(e ->> 'baptise', ''), coalesce(e ->> 'formations', ''),
      coalesce(e ->> 'familleImpact', ''), coalesce(e ->> 'familleDisciples', ''), coalesce(e ->> 'star', '')
    )
    on conflict (id) do update set
      prenom = excluded.prenom, nom = excluded.nom, telephone = excluded.telephone,
      statut = excluded.statut, date_inscription = excluded.date_inscription,
      date_validation = excluded.date_validation, fin_essai = excluded.fin_essai,
      date_confirmation = excluded.date_confirmation, date_dernier_statut = excluded.date_dernier_statut,
      pin_hash = excluded.pin_hash, pin_salt = excluded.pin_salt,
      note_superviseur = excluded.note_superviseur, eglise = excluded.eglise, baptise = excluded.baptise,
      formations = excluded.formations, famille_impact = excluded.famille_impact,
      famille_disciples = excluded.famille_disciples, star = excluded.star;
    n_disciples := n_disciples + 1;
  end loop;

  select coalesce(array_agg(value ->> 'id'), array[]::text[]) into ids
  from jsonb_array_elements(coalesce(p -> 'disciples', '[]'::jsonb));

  for e in select value from jsonb_array_elements(coalesce(p -> 'programmes', '[]'::jsonb)) loop
    if btrim(coalesce(e ->> 'id', '')) = '' then continue; end if;
    insert into public.programmes (id, nom, type, horaire, date_prog, semaine, actif, ordre, eglise)
    values (
      e ->> 'id', coalesce(e ->> 'nom', ''), coalesce(e ->> 'type', 'fixe'),
      coalesce(e ->> 'horaire', ''),
      private.importer_date(e ->> 'date'), private.importer_date(e ->> 'semaine'),
      case when btrim(coalesce(e ->> 'actif', '')) = '' then true else private.importer_bool(e ->> 'actif') end,
      coalesce(nullif(e ->> 'ordre', '')::int, 99),
      coalesce(e ->> 'eglise', '')
    )
    on conflict (id) do update set
      nom = excluded.nom, type = excluded.type, horaire = excluded.horaire,
      date_prog = excluded.date_prog, semaine = excluded.semaine, actif = excluded.actif,
      ordre = excluded.ordre, eglise = excluded.eglise;
    n_programmes := n_programmes + 1;
  end loop;
  if n_programmes > 0 then
    select coalesce(array_agg(value ->> 'id'), array[]::text[]) into prog_ids
    from jsonb_array_elements(p -> 'programmes');
    delete from public.programmes where id <> all (prog_ids);
  end if;

  for e in select value from jsonb_array_elements(coalesce(p -> 'parametres', '[]'::jsonb)) loop
    if btrim(coalesce(e ->> 'id', '')) = '' then continue; end if;
    insert into public.parametres (id, libelle, type, elements, jours_prevus, poids, actif, ordre)
    values (
      e ->> 'id', coalesce(e ->> 'libelle', ''), coalesce(e ->> 'type', 'jour'),
      coalesce(e ->> 'elements', ''), coalesce(e ->> 'joursPrevus', ''),
      coalesce(nullif(e ->> 'poids', '')::numeric, 1),
      case when btrim(coalesce(e ->> 'actif', '')) = '' then true else private.importer_bool(e ->> 'actif') end,
      coalesce(nullif(e ->> 'ordre', '')::int, 99)
    )
    on conflict (id) do update set
      libelle = excluded.libelle, type = excluded.type, elements = excluded.elements,
      jours_prevus = excluded.jours_prevus, poids = excluded.poids, actif = excluded.actif, ordre = excluded.ordre;
    n_parametres := n_parametres + 1;
  end loop;
  if n_parametres > 0 then
    select coalesce(array_agg(value ->> 'id'), array[]::text[]) into param_ids
    from jsonb_array_elements(p -> 'parametres');
    delete from public.parametres where id <> all (param_ids);
  end if;

  for e in select value from jsonb_array_elements(coalesce(p -> 'reglages', '[]'::jsonb)) loop
    if btrim(coalesce(e ->> 'cle', '')) = '' or btrim(coalesce(e ->> 'valeur', '')) = '' then continue; end if;
    if e ->> 'cle' in ('Jeton', 'AdminJeton') then continue; end if;
    if e ->> 'cle' in ('SeuilActif', 'SeuilCritique', 'SemainesEssai', 'SemainesZone') then
      insert into public.reglages (cle, valeur) values (e ->> 'cle', e ->> 'valeur')
      on conflict (cle) do update set valeur = excluded.valeur;
      n_reglages := n_reglages + 1;
    else
      insert into private.secrets as s (cle, valeur) values (e ->> 'cle', e ->> 'valeur')
      on conflict (cle) do update set valeur = excluded.valeur;
      n_secrets := n_secrets + 1;
    end if;
  end loop;

  for e in select value from jsonb_array_elements(coalesce(p -> 'suivi', '[]'::jsonb)) loop
    sem := coalesce(private.importer_date(e ->> 'semaine'), private.importer_date(split_part(e ->> 'cle', '_', 1)));
    if btrim(coalesce(e ->> 'cle', '')) = '' or sem is null then
      raise exception 'Ligne de suivi sans semaine.';
    end if;
    insert into public.suivi (
      cle, semaine, disciple_id, user_id, prenom, score, detail_score, validation, date_validation,
      commentaire_superviseur, derniere_maj, cloture, autres_enseignements, autres_programmes, cases
    ) values (
      e ->> 'cle', sem, e ->> 'discipleId',
      (select d.user_id from public.disciples d where d.id = e ->> 'discipleId'),
      coalesce(e ->> 'prenom', ''),
      coalesce(nullif(e ->> 'score', '')::int, 0),
      coalesce(e ->> 'detail', ''),
      coalesce(nullif(e ->> 'validation', ''), 'À valider'),
      private.importer_ts(e ->> 'dateValidation'),
      coalesce(e ->> 'commentaire', ''),
      coalesce(private.importer_ts(e ->> 'derniereMaj'), now()),
      private.importer_bool(e ->> 'cloture'),
      coalesce(e ->> 'autresEnseignements', ''),
      coalesce(e ->> 'autresProgrammes', ''),
      coalesce(e -> 'cases', '{}'::jsonb)
    )
    on conflict (cle) do update set
      semaine = excluded.semaine, disciple_id = excluded.disciple_id, user_id = excluded.user_id,
      prenom = excluded.prenom, score = excluded.score, detail_score = excluded.detail_score,
      validation = excluded.validation, date_validation = excluded.date_validation,
      commentaire_superviseur = excluded.commentaire_superviseur, derniere_maj = excluded.derniere_maj,
      cloture = excluded.cloture, autres_enseignements = excluded.autres_enseignements,
      autres_programmes = excluded.autres_programmes, cases = excluded.cases;
    n_suivi := n_suivi + 1;
  end loop;

  for e in select value from jsonb_array_elements(coalesce(p -> 'presences', '[]'::jsonb)) loop
    sem := coalesce(private.importer_date(e ->> 'semaine'), private.importer_date(split_part(e ->> 'cle', '_', 1)));
    if btrim(coalesce(e ->> 'cle', '')) = '' or sem is null then
      raise exception 'Présence sans semaine.';
    end if;
    insert into public.presences (
      cle, semaine, disciple_id, user_id, prenom, programme_id, present, al_heure, derniere_maj
    ) values (
      e ->> 'cle', sem, e ->> 'discipleId',
      (select d.user_id from public.disciples d where d.id = e ->> 'discipleId'),
      coalesce(e ->> 'prenom', ''), coalesce(e ->> 'programmeId', ''),
      private.importer_bool(e ->> 'present'), private.importer_bool(e ->> 'alHeure'),
      coalesce(private.importer_ts(e ->> 'derniereMaj'), now())
    )
    on conflict (cle) do update set
      semaine = excluded.semaine, disciple_id = excluded.disciple_id, user_id = excluded.user_id,
      prenom = excluded.prenom, programme_id = excluded.programme_id,
      present = excluded.present, al_heure = excluded.al_heure, derniere_maj = excluded.derniere_maj;
    n_presences := n_presences + 1;
  end loop;

  for e in select value from jsonb_array_elements(coalesce(p -> 'absences', '[]'::jsonb)) loop
    if btrim(coalesce(e ->> 'id', '')) = '' then
      raise exception 'Absence sans identifiant.';
    end if;
    insert into public.absences (
      id, date_demande, disciple_id, user_id, prenom, semaine, critere, element, libelle,
      motif, precision_motif, etat, date_decision
    ) values (
      e ->> 'id', coalesce(private.importer_ts(e ->> 'dateDemande'), now()),
      e ->> 'discipleId',
      (select d.user_id from public.disciples d where d.id = e ->> 'discipleId'),
      coalesce(e ->> 'prenom', ''), private.importer_date(e ->> 'semaine'),
      coalesce(e ->> 'critere', ''), coalesce(e ->> 'element', ''), coalesce(e ->> 'libelle', ''),
      e ->> 'motif', coalesce(e ->> 'precision', ''), e ->> 'etat',
      private.importer_ts(e ->> 'dateDecision')
    )
    on conflict (id) do update set
      date_demande = excluded.date_demande, disciple_id = excluded.disciple_id, user_id = excluded.user_id,
      prenom = excluded.prenom, semaine = excluded.semaine, critere = excluded.critere,
      element = excluded.element, libelle = excluded.libelle, motif = excluded.motif,
      precision_motif = excluded.precision_motif, etat = excluded.etat, date_decision = excluded.date_decision;
    n_absences := n_absences + 1;
  end loop;

  if cardinality(ids) > 0 then
    delete from public.historique_statuts where disciple_id = any (ids);
    delete from public.corrections where disciple_id = any (ids);
  end if;

  for e in select value from jsonb_array_elements(coalesce(p -> 'historique', '[]'::jsonb)) loop
    insert into public.historique_statuts (
      horodatage, disciple_id, user_id, prenom, ancien_statut, nouveau_statut, origine, motif
    ) values (
      coalesce(private.importer_ts(e ->> 'date'), now()),
      e ->> 'discipleId',
      (select d.user_id from public.disciples d where d.id = e ->> 'discipleId'),
      coalesce(e ->> 'prenom', ''), coalesce(e ->> 'ancien', ''), coalesce(e ->> 'nouveau', ''),
      coalesce(e ->> 'origine', ''), coalesce(e ->> 'motif', '')
    );
    n_historique := n_historique + 1;
  end loop;

  for e in select value from jsonb_array_elements(coalesce(p -> 'corrections', '[]'::jsonb)) loop
    insert into public.corrections (
      horodatage, disciple_id, user_id, semaine, critere, ancienne_valeur, nouvelle_valeur
    ) values (
      coalesce(private.importer_ts(e ->> 'date'), now()),
      e ->> 'discipleId',
      (select d.user_id from public.disciples d where d.id = e ->> 'discipleId'),
      private.importer_date(e ->> 'semaine'),
      coalesce(e ->> 'critere', ''), coalesce(e ->> 'ancienne', ''), coalesce(e ->> 'nouvelle', '')
    );
    n_corrections := n_corrections + 1;
  end loop;

  return jsonb_build_object(
    'disciples', n_disciples,
    'suivi', n_suivi,
    'presences', n_presences,
    'programmes', n_programmes,
    'parametres', n_parametres,
    'reglages', n_reglages,
    'secrets', n_secrets,
    'absences', n_absences,
    'historique_statuts', n_historique,
    'corrections', n_corrections
  );
end $$;

revoke all on function public.importer_feuille(jsonb) from public, anon, authenticated;
revoke all on function private.importer_ts(text) from public, anon, authenticated;
revoke all on function private.importer_date(text) from public, anon, authenticated;
revoke all on function private.importer_bool(text) from public, anon, authenticated;
revoke all on function private.email_import(text, text) from public, anon, authenticated;
revoke all on function private.email_dans_lot(jsonb, text) from public, anon, authenticated;

do $$
begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.importer_feuille(jsonb) to service_role;
  end if;
end $$;

comment on function public.importer_feuille(jsonb) is
  'Copie les onglets du classeur. Hash de code repris tel quel, sans colonne Jeton. Secret de service seulement.';
