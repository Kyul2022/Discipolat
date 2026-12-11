-- Connexion superviseur depuis l'écran d'accueil.
-- Le code à 4 chiffres reste exigé. Le client n'envoie pas de clé d'adresse.
-- Peut être relancé.

create or replace function private.op_login_admin(p_args jsonb) returns jsonb
language plpgsql security definer set search_path = public, private, auth, extensions as $$
declare
  slug text := coalesce(p_args ->> 0, '');
  pin text := coalesce(p_args ->> 1, '');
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

revoke all on function private.op_login_admin(jsonb) from public, anon, authenticated;
