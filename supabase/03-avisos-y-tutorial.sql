-- Registro de proveedores · Cambio 3
-- Avisos de lo que cambia el personal y tutorial de bienvenida.
-- Los avisos los crean las funciones de la web, no las tablas: una carga de datos hecha por SQL no avisa a nadie.

create table privado.avisos (
  id           bigint generated always as identity primary key,
  creado_en    timestamptz not null default clock_timestamp(),
  usuario_id   uuid references privado.usuarios(id) on delete set null,
  autor        text not null,            -- nombre en ese momento, por si luego se elimina la cuenta
  accion       text not null check (accion in ('alta', 'cambio', 'baja', 'tipo', 'categoria')),
  proveedor_id uuid references privado.proveedores(id) on delete set null,
  titulo       text not null,
  detalle      text not null default ''
);
create index avisos_creado_en on privado.avisos (creado_en desc);
create index avisos_usuario on privado.avisos (usuario_id);
create index avisos_proveedor on privado.avisos (proveedor_id);
alter table privado.avisos enable row level security;
revoke all on privado.avisos from public, anon, authenticated;

-- Quien crea la cuenta empieza sin avisos pendientes
alter table privado.usuarios add column avisos_vistos_hasta timestamptz not null default now();
alter table privado.usuarios add column tutorial_visto boolean not null default false;

-- ========== Funciones internas ==========
-- Se conservan 90 días de avisos
create function privado.avisar(u privado.usuarios, p_accion text, p_proveedor_id uuid, p_titulo text, p_detalle text) returns void
language plpgsql set search_path = '' as $$
begin
  delete from privado.avisos where creado_en < now() - interval '90 days';
  insert into privado.avisos (usuario_id, autor, accion, proveedor_id, titulo, detalle)
  values (u.id, u.nombre, p_accion, p_proveedor_id, p_titulo, coalesce(p_detalle, ''));
end $$;

create function privado.contactos_de(p_id uuid) returns jsonb language sql stable set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_array(nombre, que_hace, telefono, email, notas) order by orden), '[]') from privado.contactos where proveedor_id = p_id
$$;
revoke execute on function privado.avisar(privado.usuarios, text, uuid, text, text), privado.contactos_de(uuid) from public, anon, authenticated;

create or replace function privado.json_usuario(u privado.usuarios) returns json language sql immutable set search_path = '' as $$
  select json_build_object('id', u.id, 'nombre', u.nombre, 'puesto', u.puesto, 'es_admin', u.es_admin, 'tutorial_visto', u.tutorial_visto)
$$;

-- ========== Las funciones que cambian datos ahora avisan ==========
create or replace function public.guardar_proveedor(p_token text, p_id uuid, p_version timestamptz, p_datos jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare u privado.usuarios; actual privado.proveedores; d privado.proveedores; restriccion text;
        tipos_antes int[]; centros_antes int[]; contactos_antes jsonb; cambios text;
begin
  u := privado.usuario_de(p_token);
  if jsonb_typeof(p_datos->'tipos') is distinct from 'array' or jsonb_array_length(p_datos->'tipos') = 0 then
    raise exception 'Marca al menos una opción en "Qué ofrece".'; end if;
  if jsonb_typeof(p_datos->'centros') is distinct from 'array' or jsonb_array_length(p_datos->'centros') = 0 then
    raise exception 'Marca al menos un centro.'; end if;
  if jsonb_typeof(p_datos->'contactos') is distinct from 'array' or jsonb_array_length(p_datos->'contactos') > 30 then
    raise exception 'Revisa los contactos: puede haber 30 como máximo.'; end if;

  d.nombre := privado.limpio(p_datos->>'nombre');
  d.web := privado.limpio(p_datos->>'web');
  d.telefono := privado.limpio(p_datos->>'telefono');
  d.email := lower(privado.limpio(p_datos->>'email'));
  d.razon_social := privado.limpio(p_datos->>'razon_social');
  d.cif := upper(regexp_replace(coalesce(p_datos->>'cif', ''), '[^A-Za-z0-9]', '', 'g'));
  d.direccion := privado.limpio(p_datos->>'direccion');
  d.cp := privado.limpio(p_datos->>'cp');
  d.ciudad := privado.limpio(p_datos->>'ciudad');
  d.provincia := privado.limpio(p_datos->>'provincia');
  d.pais := privado.limpio(p_datos->>'pais');

  if p_id is null then
    insert into privado.proveedores (nombre, web, telefono, email, razon_social, cif, direccion, cp, ciudad, provincia, pais, creado_por, actualizado_por)
    values (d.nombre, d.web, d.telefono, d.email, d.razon_social, d.cif, d.direccion, d.cp, d.ciudad, d.provincia, d.pais, u.id, u.id)
    returning id into p_id;
  else
    select * into actual from privado.proveedores where id = p_id for update;
    if not found then raise exception 'Este proveedor ya no existe.'; end if;
    if actual.actualizado_en is distinct from p_version then
      raise exception 'Otra persona ha cambiado este proveedor mientras lo editabas. Cancela y ábrelo de nuevo para ver los datos actuales.';
    end if;
    select coalesce(array_agg(tipo_id order by tipo_id), '{}') into tipos_antes from privado.proveedor_tipos where proveedor_id = p_id;
    select coalesce(array_agg(centro_id order by centro_id), '{}') into centros_antes from privado.proveedor_centros where proveedor_id = p_id;
    contactos_antes := privado.contactos_de(p_id);
    update privado.proveedores
       set nombre = d.nombre, web = d.web, telefono = d.telefono, email = d.email, razon_social = d.razon_social, cif = d.cif,
           direccion = d.direccion, cp = d.cp, ciudad = d.ciudad, provincia = d.provincia, pais = d.pais,
           actualizado_por = u.id, actualizado_en = clock_timestamp()
     where id = p_id;
    delete from privado.proveedor_tipos where proveedor_id = p_id;
    delete from privado.proveedor_centros where proveedor_id = p_id;
    delete from privado.contactos where proveedor_id = p_id;
  end if;

  insert into privado.proveedor_tipos (proveedor_id, tipo_id) select distinct p_id, x::int from jsonb_array_elements_text(p_datos->'tipos') x;
  insert into privado.proveedor_centros (proveedor_id, centro_id) select distinct p_id, x::int from jsonb_array_elements_text(p_datos->'centros') x;
  insert into privado.contactos (proveedor_id, orden, nombre, que_hace, telefono, email, notas)
  select p_id, k.orden, privado.limpio(k.c->>'nombre'), privado.limpio(k.c->>'que_hace'), privado.limpio(k.c->>'telefono'),
         lower(privado.limpio(k.c->>'email')), btrim(coalesce(k.c->>'notas', ''))
    from jsonb_array_elements(p_datos->'contactos') with ordinality k(c, orden);

  if tipos_antes is null then
    perform privado.avisar(u, 'alta', p_id, d.nombre, (select string_agg(t.nombre, ', ' order by t.nombre) from privado.proveedor_tipos pt join privado.tipos t on t.id = pt.tipo_id where pt.proveedor_id = p_id));
  else
    cambios := concat_ws(', ',
      case when actual.nombre <> d.nombre then 'nombre (antes ' || actual.nombre || ')' end,
      case when actual.telefono <> d.telefono then 'teléfono' end,
      case when actual.email <> d.email then 'email' end,
      case when actual.web <> d.web then 'web' end,
      case when (actual.razon_social, actual.cif) is distinct from (d.razon_social, d.cif) then 'datos fiscales' end,
      case when (actual.direccion, actual.cp, actual.ciudad, actual.provincia, actual.pais) is distinct from (d.direccion, d.cp, d.ciudad, d.provincia, d.pais) then 'dirección' end,
      case when tipos_antes <> (select array_agg(tipo_id order by tipo_id) from privado.proveedor_tipos where proveedor_id = p_id) then 'qué ofrece' end,
      case when centros_antes <> (select array_agg(centro_id order by centro_id) from privado.proveedor_centros where proveedor_id = p_id) then 'centros' end,
      case when contactos_antes <> privado.contactos_de(p_id) then 'contactos' end);
    if cambios <> '' then perform privado.avisar(u, 'cambio', p_id, d.nombre, cambios); end if;
  end if;
  return p_id;
exception
  when unique_violation then
    get stacked diagnostics restriccion = constraint_name;
    if restriccion = 'proveedores_cif' then raise exception 'Ya hay un proveedor con ese CIF.'; end if;
    raise exception 'Ya hay un proveedor con ese nombre.';
  when check_violation or not_null_violation then
    raise exception 'Revisa los datos: el proveedor y cada contacto necesitan un nombre, y algún texto puede ser demasiado largo.';
  when foreign_key_violation then
    raise exception 'Alguna opción marcada ya no existe. Recarga la página.';
end $$;

create or replace function public.eliminar_proveedor(p_token text, p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u privado.usuarios; n text;
begin
  u := privado.admin_de(p_token);
  delete from privado.proveedores where id = p_id returning nombre into n;
  if n is not null then perform privado.avisar(u, 'baja', null, n, ''); end if;
end $$;

create or replace function public.crear_tipo(p_token text, p_categoria_id int, p_nombre text) returns int
language plpgsql security definer set search_path = '' as $$
declare nuevo int; u privado.usuarios;
begin
  u := privado.usuario_de(p_token);
  perform 1 from privado.categorias where id = p_categoria_id for update;
  if not found then raise exception 'Esa categoría ya no existe. Recarga la página.'; end if;
  if exists (select 1 from privado.tipos where categoria_id = p_categoria_id and lower(nombre) = lower(privado.limpio(p_nombre))) then
    raise exception 'Ese tipo ya está en la lista.'; end if;
  insert into privado.tipos (categoria_id, nombre, orden)
  select p_categoria_id, privado.limpio(p_nombre), coalesce(max(orden), 0) + 1 from privado.tipos where categoria_id = p_categoria_id
  returning id into nuevo;
  perform privado.avisar(u, 'tipo', null, privado.limpio(p_nombre), (select nombre from privado.categorias where id = p_categoria_id));
  return nuevo;
exception when check_violation then raise exception 'El nombre debe tener entre 2 y 60 letras.';
end $$;

create or replace function public.crear_categoria(p_token text, p_nombre text, p_tipo text) returns int
language plpgsql security definer set search_path = '' as $$
declare nueva int; u privado.usuarios;
begin
  u := privado.usuario_de(p_token);
  if char_length(privado.limpio(p_nombre)) not between 2 and 60 then raise exception 'El nombre debe tener entre 2 y 60 letras.'; end if;
  if exists (select 1 from privado.categorias where lower(nombre) = lower(privado.limpio(p_nombre))) then raise exception 'Esa categoría ya está en la lista.'; end if;
  insert into privado.categorias (nombre, orden) select privado.limpio(p_nombre), coalesce(max(orden), 0) + 1 from privado.categorias returning id into nueva;
  insert into privado.tipos (categoria_id, nombre, orden) values (nueva, privado.limpio(p_tipo), 1);
  perform privado.avisar(u, 'categoria', null, privado.limpio(p_nombre), privado.limpio(p_tipo));
  return nueva;
exception
  when check_violation then raise exception 'El nombre debe tener entre 2 y 60 letras.';
  when unique_violation then raise exception 'Esa categoría ya está en la lista.';
end $$;

-- ========== Avisos y tutorial ==========
-- Lo que hace uno mismo sale en la lista, pero no cuenta como pendiente
create function public.ver_avisos(p_token text) returns json
language plpgsql security definer set search_path = '' as $$
declare u privado.usuarios;
begin
  u := privado.usuario_de(p_token);
  return json_build_object(
    'pendientes', (select count(*) from privado.avisos a where a.creado_en > u.avisos_vistos_hasta and a.usuario_id is distinct from u.id),
    'avisos', (select coalesce(json_agg(x order by x.id desc), '[]'::json) from (
      select a.id, a.creado_en, a.autor, a.accion, a.proveedor_id, a.titulo, a.detalle, a.usuario_id is not distinct from u.id as mio,
             a.creado_en > u.avisos_vistos_hasta and a.usuario_id is distinct from u.id as pendiente
        from privado.avisos a order by a.id desc limit 100) x));
end $$;

-- p_hasta = fecha del último aviso que se ha enseñado, para no dar por visto uno que llegue entretanto
create function public.marcar_avisos(p_token text, p_hasta timestamptz) returns void
language plpgsql security definer set search_path = '' as $$
declare u privado.usuarios;
begin
  u := privado.usuario_de(p_token);
  update privado.usuarios set avisos_vistos_hasta = greatest(avisos_vistos_hasta, least(p_hasta, clock_timestamp())) where id = u.id;
end $$;

create function public.terminar_tutorial(p_token text) returns void
language plpgsql security definer set search_path = '' as $$
declare u privado.usuarios;
begin
  u := privado.usuario_de(p_token);
  update privado.usuarios set tutorial_visto = true where id = u.id;
end $$;

revoke execute on function public.ver_avisos(text), public.marcar_avisos(text, timestamptz), public.terminar_tutorial(text) from public, authenticated;
grant execute on function public.ver_avisos(text), public.marcar_avisos(text, timestamptz), public.terminar_tutorial(text) to anon;
