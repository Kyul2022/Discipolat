-- Une semaine sans ligne de suivi renvoyait editable null : la page fermait toutes les cases.
-- Seule une semaine validée, corrigée, ou trop ancienne reste en lecture seule.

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
  a_suivi boolean := false;
begin
  select * into s from public.suivi where disciple_id = p.id and semaine = p_semaine;
  a_suivi := found;
  if a_suivi then cases := s.cases; end if;
  amap := private.absences_map(p.id, p_semaine);
  pmap := private.presences_map(p.id, p_semaine);
  progs := private.programmes_semaine(p_semaine, private.eglise_de(p));
  en_cours := not private.semaine_cloturee(p_semaine);
  calc := private.calculer_score(cases, pmap, amap, progs, en_cours, auj);
  select * into r from private.reglages();
  validee := a_suivi and coalesce(s.validation in ('Validé', 'Corrigé'), false);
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
    'validation', case when a_suivi then coalesce(s.validation, 'À valider') else 'À valider' end,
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

