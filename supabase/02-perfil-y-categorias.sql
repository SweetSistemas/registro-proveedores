-- Registro de proveedores · Cambio 2
-- Cada persona edita su perfil, y todo el personal puede añadir tipos y categorías.
-- Cambiarles el nombre y quitarlos sigue siendo cosa del administrador.

-- El nombre es también con el que se entra
create function public.editar_perfil(p_token text, p_nombre text, p_puesto text) returns json
language plpgsql security definer set search_path = '' as $$
declare u privado.usuarios;
begin
  u := privado.usuario_de(p_token);
  update privado.usuarios set nombre = privado.limpio(p_nombre), puesto = privado.limpio(p_puesto) where id = u.id returning * into u;
  return privado.json_usuario(u);
exception
  when unique_violation then raise exception 'Ya hay una cuenta con ese nombre. Prueba a añadir tu segundo apellido.';
  when check_violation then raise exception 'Revisa el nombre y el puesto: son demasiado cortos o demasiado largos.';
end $$;

create function public.crear_tipo(p_token text, p_categoria_id int, p_nombre text) returns int
language plpgsql security definer set search_path = '' as $$
declare nuevo int;
begin
  perform privado.usuario_de(p_token);
  perform 1 from privado.categorias where id = p_categoria_id for update;
  if not found then raise exception 'Esa categoría ya no existe. Recarga la página.'; end if;
  if exists (select 1 from privado.tipos where categoria_id = p_categoria_id and lower(nombre) = lower(privado.limpio(p_nombre))) then
    raise exception 'Ese tipo ya está en la lista.'; end if;
  insert into privado.tipos (categoria_id, nombre, orden)
  select p_categoria_id, privado.limpio(p_nombre), coalesce(max(orden), 0) + 1 from privado.tipos where categoria_id = p_categoria_id
  returning id into nuevo;
  return nuevo;
exception when check_violation then raise exception 'El nombre debe tener entre 2 y 60 letras.';
end $$;

-- Una categoría nace con su primer tipo, porque los proveedores se apuntan en tipos
create function public.crear_categoria(p_token text, p_nombre text, p_tipo text) returns int
language plpgsql security definer set search_path = '' as $$
declare nueva int;
begin
  perform privado.usuario_de(p_token);
  if char_length(privado.limpio(p_nombre)) not between 2 and 60 then raise exception 'El nombre debe tener entre 2 y 60 letras.'; end if;
  if exists (select 1 from privado.categorias where lower(nombre) = lower(privado.limpio(p_nombre))) then raise exception 'Esa categoría ya está en la lista.'; end if;
  insert into privado.categorias (nombre, orden) select privado.limpio(p_nombre), coalesce(max(orden), 0) + 1 from privado.categorias returning id into nueva;
  insert into privado.tipos (categoria_id, nombre, orden) values (nueva, privado.limpio(p_tipo), 1);
  return nueva;
exception
  when check_violation then raise exception 'El nombre debe tener entre 2 y 60 letras.';
  when unique_violation then raise exception 'Esa categoría ya está en la lista.';
end $$;

create function public.admin_renombrar_categoria(p_token text, p_id int, p_nombre text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform privado.admin_de(p_token);
  if char_length(privado.limpio(p_nombre)) not between 2 and 60 then raise exception 'El nombre debe tener entre 2 y 60 letras.'; end if;
  if exists (select 1 from privado.categorias where lower(nombre) = lower(privado.limpio(p_nombre)) and id <> p_id) then raise exception 'Esa categoría ya está en la lista.'; end if;
  update privado.categorias set nombre = privado.limpio(p_nombre) where id = p_id;
end $$;

-- Quita la categoría con sus tipos, solo si ningún proveedor usa ninguno
create function public.admin_quitar_categoria(p_token text, p_id int) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform privado.admin_de(p_token);
  delete from privado.tipos where categoria_id = p_id;
  delete from privado.categorias where id = p_id;
exception when foreign_key_violation then raise exception 'No se puede quitar porque hay proveedores en esta categoría.';
end $$;

revoke execute on function public.editar_perfil(text, text, text), public.crear_tipo(text, int, text), public.crear_categoria(text, text, text),
  public.admin_renombrar_categoria(text, int, text), public.admin_quitar_categoria(text, int) from public, authenticated;
grant execute on function public.editar_perfil(text, text, text), public.crear_tipo(text, int, text), public.crear_categoria(text, text, text),
  public.admin_renombrar_categoria(text, int, text), public.admin_quitar_categoria(text, int) to anon;
