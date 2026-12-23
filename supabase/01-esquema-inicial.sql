-- Registro de proveedores · Esquema inicial
-- Las tablas no son accesibles desde la web. Todo pasa por funciones que comprueban la sesión.
-- El primer administrador se crea aparte (ver README) para que ningún PIN quede en el repositorio.

create extension if not exists pgcrypto with schema extensions;

create schema if not exists privado;
revoke all on schema privado from public, anon, authenticated;

-- ========== Tablas ==========
create table privado.ajustes (
  unico         boolean primary key default true check (unico),
  codigo_acceso text not null check (char_length(codigo_acceso) between 4 and 40),
  fallos_codigo int not null default 0,
  bloqueado_hasta timestamptz
);
-- Código provisional al azar. El de verdad se pone después desde la web ("Equipo") y nunca se escribe en este repositorio.
insert into privado.ajustes (codigo_acceso) values (upper(encode(extensions.gen_random_bytes(5), 'hex')));

create table privado.usuarios (
  id                uuid primary key default gen_random_uuid(),
  nombre            text not null check (char_length(nombre) between 3 and 60),
  puesto            text not null check (char_length(puesto) between 2 and 60),
  pin_hash          text not null,
  es_admin          boolean not null default false,
  intentos_fallidos int not null default 0,
  bloqueado_hasta   timestamptz,
  creado_en         timestamptz not null default now()
);
create unique index usuarios_nombre on privado.usuarios (lower(nombre));

create table privado.sesiones (
  token_hash bytea primary key,
  usuario_id uuid not null references privado.usuarios(id) on delete cascade,
  caduca_en  timestamptz not null default now() + interval '30 days'
);
create index sesiones_usuario on privado.sesiones (usuario_id);

-- Listas que se eligen al apuntar un proveedor
create table privado.categorias (
  id     int generated always as identity primary key,
  nombre text not null unique,
  orden  int not null
);
create table privado.tipos (
  id           int generated always as identity primary key,
  categoria_id int not null references privado.categorias(id),
  nombre       text not null check (char_length(nombre) between 2 and 60),
  orden        int not null,
  unique (categoria_id, nombre)
);
create table privado.centros (
  id     int generated always as identity primary key,
  nombre text not null unique check (char_length(nombre) between 2 and 60),
  orden  int not null
);
insert into privado.categorias (nombre, orden) values ('Sistemas informáticos', 1), ('Suministros', 2), ('Servicios', 3);
insert into privado.tipos (categoria_id, nombre, orden)
select c.id, t.nombre, t.orden from privado.categorias c, unnest(array[
  'PMS', 'Channel manager', 'Motor de reservas', 'Canal de venta (OTA)', 'Revenue management', 'CRM y mensajería', 'Pagos', 'Cerraduras', 'TPV', 'Control horario', 'Contabilidad', 'Email marketing', 'Ofimática y correo', 'Cámaras', 'Red y wifi', 'Conexión a internet', 'Telefonía'
]) with ordinality t(nombre, orden) where c.nombre = 'Sistemas informáticos';
insert into privado.tipos (categoria_id, nombre, orden)
select c.id, t.nombre, t.orden from privado.categorias c, unnest(array[
  'Lavandería', 'Lencería y textil', 'Productos de limpieza', 'Amenities', 'Alimentación', 'Bebidas', 'Material de oficina', 'Electricidad', 'Agua', 'Gas'
]) with ordinality t(nombre, orden) where c.nombre = 'Suministros';
insert into privado.tipos (categoria_id, nombre, orden)
select c.id, t.nombre, t.orden from privado.categorias c, unnest(array[
  'Mantenimiento general', 'Ascensores', 'Climatización', 'Instalación eléctrica', 'Fontanería', 'Piscina', 'Legionela', 'Control de plagas', 'Protección contra incendios', 'Seguridad y alarmas', 'Seguridad informática', 'Soporte informático', 'Limpieza externa', 'Recogida de residuos', 'Seguros', 'Prevención de riesgos laborales', 'Protección de datos', 'Asesoría'
]) with ordinality t(nombre, orden) where c.nombre = 'Servicios';
insert into privado.centros (nombre, orden) select c.nombre, c.orden from unnest(array[
  'Meraki Beach Hotel', 'Hostal Comercio Denia', 'Saman Hotel Boutique', 'Sweet Hotel Continental', 'Sweet Hotel Renasa',
  'Villa Dolce Vita', 'Hotel Rhys Denia', 'Mirador de Racó Calent', 'Nommadas Jero', 'Nommadas Cotty'
]) with ordinality c(nombre, orden);

create table privado.proveedores (
  id              uuid primary key default gen_random_uuid(),
  nombre          text not null check (char_length(nombre) between 2 and 120),
  web             text not null default '' check (char_length(web) <= 200),
  telefono        text not null default '' check (char_length(telefono) <= 40),
  email           text not null default '' check (char_length(email) <= 160),
  razon_social    text not null default '' check (char_length(razon_social) <= 160),
  cif             text not null default '' check (char_length(cif) <= 20),
  direccion       text not null default '' check (char_length(direccion) <= 200),
  cp              text not null default '' check (char_length(cp) <= 12),
  ciudad          text not null default '' check (char_length(ciudad) <= 80),
  provincia       text not null default '' check (char_length(provincia) <= 80),
  pais            text not null default '' check (char_length(pais) <= 60),
  creado_por      uuid references privado.usuarios(id) on delete set null,
  creado_en       timestamptz not null default now(),
  actualizado_por uuid references privado.usuarios(id) on delete set null,
  actualizado_en  timestamptz not null default now()
);
create unique index proveedores_nombre on privado.proveedores (lower(nombre));
create unique index proveedores_cif on privado.proveedores (cif) where cif <> '';
create index proveedores_creado_por on privado.proveedores (creado_por);
create index proveedores_actualizado_por on privado.proveedores (actualizado_por);

create table privado.proveedor_tipos (
  proveedor_id uuid not null references privado.proveedores(id) on delete cascade,
  tipo_id      int not null references privado.tipos(id),
  primary key (proveedor_id, tipo_id)
);
create index proveedor_tipos_tipo on privado.proveedor_tipos (tipo_id);
create table privado.proveedor_centros (
  proveedor_id uuid not null references privado.proveedores(id) on delete cascade,
  centro_id    int not null references privado.centros(id),
  primary key (proveedor_id, centro_id)
);
create index proveedor_centros_centro on privado.proveedor_centros (centro_id);
create table privado.contactos (
  id           uuid primary key default gen_random_uuid(),
  proveedor_id uuid not null references privado.proveedores(id) on delete cascade,
  orden        int not null,
  nombre       text not null check (char_length(nombre) between 2 and 120),
  que_hace     text not null default '' check (char_length(que_hace) <= 120),
  telefono     text not null default '' check (char_length(telefono) <= 40),
  email        text not null default '' check (char_length(email) <= 160),
  notas        text not null default '' check (char_length(notas) <= 1000)
);
create index contactos_proveedor on privado.contactos (proveedor_id);

alter table privado.ajustes     enable row level security;
alter table privado.usuarios    enable row level security;
alter table privado.sesiones    enable row level security;
alter table privado.proveedores enable row level security;
alter table privado.categorias enable row level security;
alter table privado.tipos enable row level security;
alter table privado.centros enable row level security;
alter table privado.proveedor_tipos enable row level security;
alter table privado.proveedor_centros enable row level security;
alter table privado.contactos enable row level security;
revoke all on all tables in schema privado from public, anon, authenticated;

-- ========== Funciones internas ==========
create function privado.limpio(t text) returns text language sql immutable set search_path = '' as $$
  select regexp_replace(btrim(coalesce(t, '')), '\s+', ' ', 'g')
$$;

create function privado.hash_pin(p_pin text) returns text language plpgsql set search_path = '' as $$
begin
  if coalesce(p_pin, '') !~ '^[0-9]{4}$' then raise exception 'El PIN debe tener 4 cifras.'; end if;
  return extensions.crypt(p_pin, extensions.gen_salt('bf', 8));
end $$;

create function privado.usuario_de(p_token text) returns privado.usuarios
language plpgsql stable set search_path = '' as $$
declare u privado.usuarios;
begin
  select x.* into u from privado.sesiones s join privado.usuarios x on x.id = s.usuario_id
   where s.token_hash = extensions.digest(coalesce(p_token, ''), 'sha256') and s.caduca_en > now();
  if not found then raise exception 'Tu sesión ha caducado. Vuelve a entrar.' using errcode = 'P0401'; end if;
  return u;
end $$;

create function privado.admin_de(p_token text) returns privado.usuarios
language plpgsql stable set search_path = '' as $$
declare u privado.usuarios;
begin
  u := privado.usuario_de(p_token);
  if not u.es_admin then raise exception 'Solo un administrador puede hacer esto.'; end if;
  return u;
end $$;

create function privado.json_usuario(u privado.usuarios) returns json language sql immutable set search_path = '' as $$
  select json_build_object('id', u.id, 'nombre', u.nombre, 'puesto', u.puesto, 'es_admin', u.es_admin)
$$;

create function privado.abrir_sesion(u privado.usuarios) returns json language plpgsql set search_path = '' as $$
declare t text := encode(extensions.gen_random_bytes(32), 'hex');
begin
  delete from privado.sesiones where caduca_en < now();
  insert into privado.sesiones (token_hash, usuario_id) values (extensions.digest(t, 'sha256'), u.id);
  return json_build_object('token', t, 'usuario', privado.json_usuario(u));
end $$;

revoke execute on all functions in schema privado from public, anon, authenticated;

-- ========== Entrar y crear cuenta ==========
-- Devuelve {error} en vez de lanzar excepción cuando falla el código, para que los fallos queden contados.
-- Cada 10 códigos erróneos seguidos se cierran las altas: 1 hora la primera vez y el doble cada vez, hasta 24 horas.
create function public.registrarse(p_codigo text, p_nombre text, p_puesto text, p_pin text) returns json
language plpgsql security definer set search_path = '' as $$
declare u privado.usuarios; a privado.ajustes;
begin
  select * into a from privado.ajustes for update;
  if a.bloqueado_hasta > now() then
    return json_build_object('error', 'Ha habido demasiados códigos erróneos y las altas están cerradas un rato. Avisa al administrador.');
  end if;
  if upper(a.codigo_acceso) <> upper(btrim(coalesce(p_codigo, ''))) then
    update privado.ajustes
       set fallos_codigo = a.fallos_codigo + 1,
           bloqueado_hasta = case when (a.fallos_codigo + 1) % 10 = 0
             then now() + least(interval '1 hour' * power(2, least((a.fallos_codigo + 1) / 10 - 1, 10)), interval '24 hours') end
     where unico;
    return json_build_object('error', 'El código de empresa no es correcto. Pídeselo al administrador.');
  end if;
  update privado.ajustes set fallos_codigo = 0, bloqueado_hasta = null where unico;
  insert into privado.usuarios (nombre, puesto, pin_hash)
  values (privado.limpio(p_nombre), privado.limpio(p_puesto), privado.hash_pin(p_pin))
  returning * into u;
  return privado.abrir_sesion(u);
exception
  when unique_violation then raise exception 'Ya hay una cuenta con ese nombre. Entra con tu PIN o añade tu segundo apellido.';
  when check_violation or not_null_violation then raise exception 'Revisa el nombre y el puesto.';
end $$;

-- Devuelve {error} en vez de lanzar excepción para que los intentos fallidos queden guardados.
-- Cada 5 fallos seguidos se bloquea la cuenta: 15 minutos la primera vez y el doble cada vez, hasta 24 horas.
create function public.entrar(p_nombre text, p_pin text) returns json
language plpgsql security definer set search_path = '' as $$
declare u privado.usuarios;
begin
  select * into u from privado.usuarios where lower(nombre) = lower(privado.limpio(p_nombre)) for update;
  if not found then return json_build_object('error', 'El nombre o el PIN no son correctos.'); end if;
  if u.bloqueado_hasta > now() then
    return json_build_object('error', 'Demasiados intentos fallidos. Espera un rato o pide al administrador un PIN nuevo.');
  end if;
  if extensions.crypt(coalesce(p_pin, ''), u.pin_hash) <> u.pin_hash then
    update privado.usuarios
       set intentos_fallidos = u.intentos_fallidos + 1,
           bloqueado_hasta   = case when (u.intentos_fallidos + 1) % 5 = 0
             then now() + least(interval '15 minutes' * power(2, least((u.intentos_fallidos + 1) / 5 - 1, 10)), interval '24 hours') end
     where id = u.id;
    return json_build_object('error', 'El nombre o el PIN no son correctos.');
  end if;
  update privado.usuarios set intentos_fallidos = 0, bloqueado_hasta = null where id = u.id;
  return privado.abrir_sesion(u);
end $$;

create function public.yo(p_token text) returns json
language plpgsql security definer set search_path = '' as $$
begin return privado.json_usuario(privado.usuario_de(p_token)); end $$;

create function public.salir(p_token text) returns void
language sql security definer set search_path = '' as $$
  delete from privado.sesiones where token_hash = extensions.digest(coalesce(p_token, ''), 'sha256')
$$;

-- Al cambiar el PIN se cierran las demás sesiones de esa persona
create function public.cambiar_pin(p_token text, p_pin text) returns void
language plpgsql security definer set search_path = '' as $$
declare u privado.usuarios;
begin
  u := privado.usuario_de(p_token);
  update privado.usuarios set pin_hash = privado.hash_pin(p_pin) where id = u.id;
  delete from privado.sesiones where usuario_id = u.id and token_hash <> extensions.digest(p_token, 'sha256');
end $$;

-- ========== Proveedores ==========
-- Todo lo que la web necesita para pintarse: las listas y los proveedores con sus contactos
create function public.abrir_registro(p_token text) returns json
language plpgsql security definer set search_path = '' as $$
begin
  perform privado.usuario_de(p_token);
  return json_build_object(
    'categorias', (select json_agg(json_build_object('id', c.id, 'nombre', c.nombre, 'tipos',
        (select coalesce(json_agg(json_build_object('id', t.id, 'nombre', t.nombre) order by t.orden, t.id), '[]'::json) from privado.tipos t where t.categoria_id = c.id)
      ) order by c.orden, c.id) from privado.categorias c),
    'centros', (select json_agg(json_build_object('id', c.id, 'nombre', c.nombre) order by c.orden, c.id) from privado.centros c),
    'proveedores', (select coalesce(json_agg(x), '[]'::json) from (
      select p.id, p.nombre, p.web, p.telefono, p.email, p.razon_social, p.cif, p.direccion, p.cp, p.ciudad, p.provincia, p.pais,
             p.creado_en, p.actualizado_en, c.nombre as creado_por, a.nombre as actualizado_por,
             (select coalesce(json_agg(pt.tipo_id), '[]'::json) from privado.proveedor_tipos pt where pt.proveedor_id = p.id) as tipos,
             (select coalesce(json_agg(pc.centro_id), '[]'::json) from privado.proveedor_centros pc where pc.proveedor_id = p.id) as centros,
             (select coalesce(json_agg(json_build_object('nombre', k.nombre, 'que_hace', k.que_hace, 'telefono', k.telefono, 'email', k.email, 'notas', k.notas) order by k.orden), '[]'::json)
                from privado.contactos k where k.proveedor_id = p.id) as contactos
        from privado.proveedores p
        left join privado.usuarios c on c.id = p.creado_por
        left join privado.usuarios a on a.id = p.actualizado_por
    ) x));
end $$;

-- p_id nulo = alta. p_version = actualizado_en que veía quien edita, para no pisar cambios de otra persona.
create function public.guardar_proveedor(p_token text, p_id uuid, p_version timestamptz, p_datos jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare u privado.usuarios; actual privado.proveedores; d privado.proveedores; restriccion text;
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

create function public.eliminar_proveedor(p_token text, p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform privado.admin_de(p_token);
  delete from privado.proveedores where id = p_id;
end $$;

-- ========== Administración ==========
create function public.admin_panel(p_token text) returns json
language plpgsql security definer set search_path = '' as $$
begin
  perform privado.admin_de(p_token);
  return json_build_object(
    'codigo', (select codigo_acceso from privado.ajustes),
    'usuarios', (select json_agg(privado.json_usuario(x) order by lower(x.nombre)) from privado.usuarios x));
end $$;

-- Al cambiar el código se reabren las altas si estaban bloqueadas
create function public.admin_cambiar_codigo(p_token text, p_codigo text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform privado.admin_de(p_token);
  if char_length(btrim(coalesce(p_codigo, ''))) not between 4 and 40 then raise exception 'El código debe tener entre 4 y 40 caracteres.'; end if;
  update privado.ajustes set codigo_acceso = btrim(p_codigo), fallos_codigo = 0, bloqueado_hasta = null where unico;
end $$;

-- Tipos (con p_categoria_id) y centros (sin él). p_id nulo = añadir; si no, cambiar el nombre.
create function public.admin_guardar_opcion(p_token text, p_categoria_id int, p_id int, p_nombre text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform privado.admin_de(p_token);
  if p_categoria_id is null then
    if exists (select 1 from privado.centros where lower(nombre) = lower(privado.limpio(p_nombre)) and id is distinct from p_id) then raise exception 'Ese centro ya está en la lista.'; end if;
    if p_id is null then insert into privado.centros (nombre, orden) select privado.limpio(p_nombre), coalesce(max(orden), 0) + 1 from privado.centros;
    else update privado.centros set nombre = privado.limpio(p_nombre) where id = p_id; end if;
  else
    if exists (select 1 from privado.tipos where categoria_id = p_categoria_id and lower(nombre) = lower(privado.limpio(p_nombre)) and id is distinct from p_id) then raise exception 'Ese tipo ya está en la lista.'; end if;
    if p_id is null then insert into privado.tipos (categoria_id, nombre, orden) select p_categoria_id, privado.limpio(p_nombre), coalesce(max(orden), 0) + 1 from privado.tipos where categoria_id = p_categoria_id;
    else update privado.tipos set nombre = privado.limpio(p_nombre) where id = p_id and categoria_id = p_categoria_id; end if;
  end if;
exception when check_violation or foreign_key_violation then raise exception 'El nombre debe tener entre 2 y 60 letras.';
end $$;

create function public.admin_quitar_opcion(p_token text, p_categoria_id int, p_id int) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform privado.admin_de(p_token);
  if p_categoria_id is null then delete from privado.centros where id = p_id;
  else delete from privado.tipos where id = p_id and categoria_id = p_categoria_id; end if;
exception when foreign_key_violation then raise exception 'No se puede quitar porque hay proveedores que lo tienen marcado.';
end $$;

-- Pone un PIN provisional, lo devuelve para dárselo a la persona y cierra sus sesiones
create function public.admin_restablecer_pin(p_token text, p_usuario_id uuid) returns text
language plpgsql security definer set search_path = '' as $$
declare b bytea := extensions.gen_random_bytes(4); n text;
begin
  perform privado.admin_de(p_token);
  n := lpad((((get_byte(b,0) & 127)::bigint * 16777216 + get_byte(b,1) * 65536 + get_byte(b,2) * 256 + get_byte(b,3)) % 10000)::text, 4, '0');
  update privado.usuarios set pin_hash = privado.hash_pin(n), intentos_fallidos = 0, bloqueado_hasta = null where id = p_usuario_id;
  if not found then raise exception 'Esa persona ya no tiene cuenta.'; end if;
  delete from privado.sesiones where usuario_id = p_usuario_id;
  return n;
end $$;

create function public.admin_cambiar_rol(p_token text, p_usuario_id uuid, p_es_admin boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare u privado.usuarios;
begin
  u := privado.admin_de(p_token);
  if p_usuario_id = u.id then raise exception 'No puedes cambiar tu propio rol.'; end if;
  update privado.usuarios set es_admin = p_es_admin where id = p_usuario_id;
end $$;

-- Sus proveedores se conservan
create function public.admin_eliminar_usuario(p_token text, p_usuario_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u privado.usuarios;
begin
  u := privado.admin_de(p_token);
  if p_usuario_id = u.id then raise exception 'No puedes eliminar tu propia cuenta.'; end if;
  delete from privado.usuarios where id = p_usuario_id;
end $$;

do $$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p where p.pronamespace = 'public'::regnamespace
    and p.proname in ('registrarse', 'entrar', 'yo', 'salir', 'cambiar_pin', 'abrir_registro', 'guardar_proveedor', 'eliminar_proveedor',
      'admin_panel', 'admin_cambiar_codigo', 'admin_guardar_opcion', 'admin_quitar_opcion', 'admin_restablecer_pin', 'admin_cambiar_rol', 'admin_eliminar_usuario')
  loop
    execute format('revoke execute on function %s from public, authenticated', f);
    execute format('grant execute on function %s to anon', f);
  end loop;
end $$;
