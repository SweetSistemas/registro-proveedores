// Prueba completa: aplica supabase/*.sql en un PostgreSQL local temporal y recorre la web con un navegador.
// Uso: PGHOST=... PGUSER=... node pruebas/prueba.mjs [carpeta para capturas]
import { chromium } from 'playwright';
import { execFileSync } from 'node:child_process';
import { readFileSync, readdirSync } from 'node:fs';
import assert from 'node:assert/strict';

const raiz = new URL('..', import.meta.url).pathname, capturas = process.argv[2], BD = 'prueba_proveedores';
const psql = (bd, sql, ...args) => execFileSync('psql', ['-qAtX', '-v', 'ON_ERROR_STOP=1', '-v', 'VERBOSITY=verbose', '-d', bd, ...args], { input: sql, encoding: 'utf8', stdio: 'pipe' }).trim();
psql('postgres', `drop database if exists ${BD}`);
psql('postgres', `create database ${BD}`);
psql(BD, `do $$ begin create role anon; exception when duplicate_object then null; end $$;
  do $$ begin create role authenticated; exception when duplicate_object then null; end $$;
  create schema extensions; grant usage on schema extensions to anon;`);
for (const f of readdirSync(raiz + 'supabase').sort()) psql(BD, readFileSync(raiz + 'supabase/' + f, 'utf8'));
psql(BD, `insert into privado.usuarios (nombre, puesto, pin_hash, es_admin) values ('Ana Admin', 'Sistemas', privado.hash_pin('1111'), true)`);
const codigo = psql(BD, 'select codigo_acceso from privado.ajustes');

// Hace de API de Supabase: llama a la función como el rol anon
const lit = v => v === null ? 'null' : `'${(typeof v === 'object' ? JSON.stringify(v) : String(v)).replace(/'/g, "''")}'`;
function rpc(fn, args) {
  const params = Object.entries(args).map(([k, v]) => `${k} => ${lit(v)}`).join(', ');
  try {
    const r = psql(BD, `set standard_conforming_strings = on; set role anon; select coalesce(to_json(public.${fn}(${params}))::text, 'null');`);
    return { status: 200, body: r || 'null' };
  } catch (e) {
    const m = /ERROR:\s+(\w{5}): (.*)/.exec(e.stderr);
    return { status: 400, body: JSON.stringify({ code: m?.[1], message: m?.[2] }) };
  }
}

// ---------- Permisos ----------
for (const t of ['ajustes', 'usuarios', 'sesiones', 'proveedores', 'categorias', 'tipos', 'centros', 'proveedor_tipos', 'proveedor_centros', 'contactos', 'avisos'])
  assert.throws(() => psql(BD, `set role anon; select * from privado.${t}`), /permission denied/);
assert.throws(() => psql(BD, `set role anon; select privado.hash_pin('1234')`), /permission denied/);
assert.equal(psql(BD, `select count(*) from pg_proc where pronamespace = 'public'::regnamespace and has_function_privilege('authenticated', oid, 'execute')`), '0');
for (const fn of ['abrir_registro', 'admin_panel', 'yo', 'ver_avisos', 'terminar_tutorial']) assert.match(rpc(fn, { p_token: 'x' }).body, /P0401/);
assert.match(rpc('registrarse', { p_codigo: 'malo', p_nombre: 'Intruso X', p_puesto: 'Nada', p_pin: '1234' }).body, /código de empresa/);

// ---------- Web ----------
const navegador = await chromium.launch();
const contexto = await navegador.newContext({ viewport: { width: 1280, height: 860 }, locale: 'es-ES', timezoneId: 'Europe/Madrid' });
await contexto.route('https://*.supabase.co/**', r => r.fulfill({ contentType: 'application/json', headers: { 'access-control-allow-origin': '*', 'access-control-allow-headers': '*' }, ...(r.request().method() === 'OPTIONS' ? { status: 204 } : rpc(new URL(r.request().url()).pathname.split('/').pop(), r.request().postDataJSON())) }));
await contexto.route('https://registro.prueba/', r => r.fulfill({ contentType: 'text/html', body: readFileSync(raiz + 'index.html', 'utf8') }));
const pagina = await contexto.newPage(), errores = [];
pagina.on('pageerror', e => errores.push(e.message));
pagina.on('console', m => { if (m.type() === 'error' && !/400|Failed to load resource/.test(m.text())) errores.push(m.text()); });
const foto = n => capturas && pagina.screenshot({ path: `${capturas}/${n}.png` });
const pulsar = n => pagina.getByRole('button', { name: n, exact: true }).last().click();
const espera = t => pagina.getByText(t).first().waitFor({ timeout: 5000 });
// El globo del tutorial se ve entero
const dentro = async () => assert.ok(await pagina.locator('.globo').evaluate(e => { const c = e.getBoundingClientRect(); return c.left >= 0 && c.top >= 0 && c.right <= innerWidth && c.bottom <= innerHeight; }), 'globo fuera de la pantalla');
const entrar = async (n, p) => { await pagina.getByLabel('Nombre y apellido').fill(n); await pagina.getByLabel('PIN').fill(p); await pulsar('Entrar'); };

await pagina.goto('https://registro.prueba/');
await foto('1-entrar');
await entrar('ana admin', '9999'); await espera('no son correctos');

// Alta de una empleada con el código
await pulsar('Es mi primera vez: crear cuenta');
await pagina.getByLabel('Código de empresa').fill(codigo.toLowerCase());
await pagina.getByLabel('Nombre y apellido').fill('  Berta   Pérez ');
await pagina.getByLabel('Puesto').fill('Recepción');
await pagina.getByLabel('PIN de 4 cifras').fill('2222'); await pagina.getByLabel('Repite el PIN').fill('2223');
await pulsar('Crear cuenta'); await espera('no coinciden');
await pagina.getByLabel('Repite el PIN').fill('2222'); await pulsar('Crear cuenta');
// La primera vez sale el tutorial; al terminarlo no vuelve a salir solo
await espera('Así funciona el registro'); await foto('13-tutorial');
for (const t of ['Busca y filtra', 'Mira por categoría', 'Abre una ficha', 'Añade un proveedor', 'Entérate de los cambios', 'Tu perfil']) { await pulsar('Siguiente'); await espera(t); await dentro(); if (t.startsWith('Entérate')) { await pagina.waitForTimeout(350); await foto('14-tutorial-avisos'); } }
await Promise.all([pagina.waitForResponse(/terminar_tutorial/), pulsar('Empezar')]); await pagina.reload(); await espera('Todavía no hay proveedores'); assert.ok(!(await pagina.locator('#guia').isVisible()));
await pulsar('Cómo funciona'); await espera('1 de 7'); await pagina.keyboard.press('Escape');
await espera('Todavía no hay proveedores'); await foto('2-vacia');
assert.equal(await pagina.getByRole('button', { name: 'Equipo' }).count(), 0);

const v = pagina.locator('#ventana');
const guardar = n => v.getByRole('button', { name: n }).click();
const alta = async (nombre, tipos, mas = {}, contactos = []) => {
  await pagina.locator('.buscador').getByRole('button', { name: 'Añadir proveedor' }).click();
  await v.getByLabel('Nombre').first().fill(nombre);
  for (const t of tipos) await v.getByLabel(t, { exact: true }).check();
  for (const [k, t] of Object.entries(mas)) await v.getByLabel(k, { exact: true }).fill(t);
  for (const c of contactos) {
    await guardar('Añadir contacto');
    for (const [k, t] of Object.entries(c)) await v.locator('.contacto').last().getByLabel(k, { exact: true }).fill(t);
  }
  await guardar('Añadir proveedor');
};
await alta('Panadería Ejemplo', []); await espera('Marca al menos una opción');
await v.getByLabel('Alimentación').check(); await guardar('Añadir proveedor'); await espera('Marca al menos un centro');
await pagina.keyboard.press('Escape'); assert.ok(await v.isVisible()); await pulsar('Cancelar');

await alta('Panadería Ejemplo', ['Alimentación', 'Bebidas', 'Seguros', 'Saman Hotel Boutique', 'Villa Dolce Vita'],
  { 'Teléfono general': '600 000 001', 'Email general': 'Pedidos@Ejemplo.com', Web: 'www.example.com', 'Razón social': 'Ejemplo S.L.', CIF: 'b-00000001', 'Dirección': 'Calle Falsa 1', 'C.P.': '00000', Ciudad: 'Valencia', Provincia: 'Valencia' },
  [{ Nombre: 'Lucía Prueba', 'Qué hace': 'Comercial', 'Teléfono': '600 000 003', Mail: 'lucia@ejemplo.com', Notas: 'Llamar por la mañana\nReparte los lunes' }, { Nombre: 'Marcos Prueba', 'Qué hace': 'Facturación' }]);
await espera('Proveedor añadido'); assert.equal(await pagina.locator('.fila').count(), 3);
await alta('<img src=x onerror=alert(1)>', ['Gas', 'Saman Hotel Boutique'], { 'Dirección': '=1+1' }); await espera('2 proveedores');
await alta('Ñandú Lavandería', ['Lavandería', 'Saman Hotel Boutique', 'Villa Dolce Vita', 'Nommadas Jero'], { 'Teléfono general': '+34 600 000 002' }); await espera('3 proveedores');
await alta('Red de prueba', ['Red y wifi', 'Telefonía', 'Soporte informático', 'Nommadas Jero']); await espera('4 proveedores');
assert.equal(await pagina.locator('main img').count(), 0);
assert.deepEqual(await pagina.locator('.categoria > h2').evaluateAll(x => x.map(y => y.firstChild.data)), ['Sistemas informáticos', 'Suministros', 'Servicios']);

// Duplicados
await alta('panadería  ejemplo', ['Agua', 'Saman Hotel Boutique']); await espera('Ya hay un proveedor con ese nombre');
await v.getByLabel('Nombre').first().fill('Otra'); await v.getByLabel('CIF').fill('B00000001');
await guardar('Añadir proveedor'); await espera('ese CIF');
await v.evaluate(x => { x.scrollTop = 0; }); await foto('3-formulario'); await pulsar('Cancelar'); if (capturas) await pagina.evaluate(() => { document.querySelector('#aviso').hidePopover(); for (const t of document.querySelectorAll('.tipo')) if (t.textContent.includes('<img')) t.remove(); });
await foto('4-principal');

// Tema: sistema, claro y oscuro; se recuerda al recargar
const fondo = () => pagina.evaluate(() => getComputedStyle(document.querySelector('.buscador')).backgroundColor);
const claro = await fondo();
await pagina.emulateMedia({ colorScheme: 'dark' }); const oscuro = await fondo(); assert.notEqual(claro, oscuro);
await pagina.getByLabel('Tema', { exact: true }).selectOption('claro'); assert.equal(await fondo(), claro);
await pagina.emulateMedia({ colorScheme: 'light' }); await pagina.getByLabel('Tema', { exact: true }).selectOption('oscuro'); await pagina.reload(); await espera('4 proveedores');
assert.equal(await fondo(), oscuro); await foto('10-oscuro'); if (capturas) { await pagina.setViewportSize({ width: 1920, height: 1080 }); await pagina.evaluate(() => scrollTo(0, 620)); await foto('12-ancho'); await pagina.evaluate(() => scrollTo(0, 0)); await pagina.setViewportSize({ width: 1280, height: 860 }); }
await pagina.getByRole('button', { name: 'Panadería Ejemplo' }).first().click(); await pulsar('Editar'); await foto('11-oscuro-formulario'); await pulsar('Cancelar');
await pagina.getByLabel('Tema', { exact: true }).selectOption('sistema'); assert.equal(await fondo(), claro);

// Buscar y filtrar
const buscar = pagina.getByLabel('Buscar');
await buscar.fill('panaderia lucia'); await espera('1 proveedor');
await buscar.fill('600000003'); assert.equal(await pagina.locator('.fila').count(), 3);
await buscar.fill('');
await pagina.getByLabel('Qué ofrece').selectOption({ label: 'Seguros' }); assert.equal(await pagina.locator('.fila').count(), 1);
await pagina.getByLabel('Qué ofrece').selectOption(''); await pagina.getByLabel('Centro').selectOption({ label: 'Nommadas Jero' }); await espera('2 proveedores');
await pagina.getByLabel('Centro').selectOption('');

// Conflicto de edición; quitar un contacto y un tipo
const abrirFicha = n => pagina.getByRole('button', { name: n }).first().click();
await abrirFicha('Panadería Ejemplo'); await espera('Reparte los lunes'); await foto('5-ficha');
assert.equal(await v.locator('dt', { hasText: 'Suministros' }).locator('+ dd').textContent(), 'Alimentación, Bebidas');
assert.ok(!(await v.textContent()).includes('[object'));
assert.equal(await pagina.getByRole('button', { name: 'Eliminar' }).count(), 0);
await pulsar('Editar'); assert.equal(await v.locator('.contacto').count(), 2);
psql(BD, `update privado.proveedores set actualizado_en = clock_timestamp() where nombre = 'Panadería Ejemplo'`);
await guardar('Guardar cambios'); await espera('Otra persona ha cambiado');
await pulsar('Cancelar'); await pagina.reload(); await abrirFicha('Panadería Ejemplo'); await pulsar('Editar');
await v.locator('.contacto').last().getByText('Quitar contacto').click(); await v.getByLabel('Seguros').uncheck();
await guardar('Guardar cambios'); await espera('Cambios guardados'); assert.equal(await pagina.locator('.fila', { hasText: 'Panadería' }).count(), 2);
assert.equal(psql(BD, 'select string_agg(nombre, $$,$$) from privado.contactos'), 'Lucía Prueba');

// Descarga
const [archivo] = await Promise.all([pagina.waitForEvent('download'), pulsar('Descargar para Excel')]);
const csv = readFileSync(await archivo.path(), 'utf8');
assert.ok(csv.includes(`"'=1+1"`) && csv.includes('"+34 600 000 002"') && csv.includes('"pedidos@ejemplo.com"'));

// Una empleada no puede usar las funciones de administrador
const tokenBerta = await pagina.evaluate(() => localStorage.getItem('proveedores-sesion'));
assert.match(rpc('admin_panel', { p_token: tokenBerta }).body, /Solo un administrador/);
assert.match(rpc('eliminar_proveedor', { p_token: tokenBerta, p_id: '00000000-0000-0000-0000-000000000000' }).body, /Solo un administrador/);

// Administración
// Perfil
await pagina.getByLabel('Mi perfil').click(); await v.getByLabel('Nombre y apellido').fill('ana admin'); await pulsar('Guardar perfil'); await espera('Ya hay una cuenta con ese nombre');
await v.getByLabel('Nombre y apellido').fill('Berta  Pérez Gil'); await v.getByLabel('Puesto').fill('Gobernanta'); await foto('9-perfil'); await pulsar('Guardar perfil'); await espera('Perfil guardado');
await pagina.getByRole('button', { name: 'Mi perfil' }).getByText('Berta Pérez Gil').waitFor();

// Tipos y categorías nuevas, sin perder lo escrito en el formulario
await pagina.getByLabel('Añadir proveedor de Amenities').click(); assert.ok(await v.getByLabel('Amenities').isChecked());
await v.getByLabel('Nombre', { exact: true }).fill('Flores de prueba');
const suministros = v.locator('fieldset', { hasText: 'Amenities' });
await suministros.getByText('Añadir otro tipo').click(); await suministros.getByPlaceholder('Tipo nuevo').fill('amenities'); await suministros.getByRole('button', { name: 'Añadir', exact: true }).click(); await espera('ya está en la lista');
await suministros.getByPlaceholder('Tipo nuevo').fill('Flores'); await pagina.keyboard.press('Enter'); await v.getByLabel('Flores', { exact: true }).waitFor(); assert.ok(await v.getByLabel('Flores', { exact: true }).isChecked());
await v.getByText('Añadir otra categoría').click(); await v.getByPlaceholder('Categoría nueva').fill('Eventos'); await v.getByPlaceholder('Su primer tipo').fill('Música');
await v.locator('.enlinea:visible').getByRole('button', { name: 'Añadir' }).click(); assert.ok(await v.getByLabel('Música').isChecked());
assert.equal(await v.getByLabel('Nombre', { exact: true }).inputValue(), 'Flores de prueba');
await v.getByLabel('Villa Dolce Vita').check(); await guardar('Añadir proveedor'); await espera('Proveedor añadido');
assert.deepEqual(await pagina.locator('.categoria > h2').allTextContents(), ['Sistemas informáticos1 proveedor', 'Suministros4 proveedores', 'Servicios1 proveedor', 'Eventos1 proveedor']);
await pagina.locator('.pestanas').getByText('Eventos').click(); assert.equal(await pagina.locator('.categoria').count(), 1); await pagina.locator('.pestanas').getByText('Todas').click();
for (const [f, a] of [['admin_renombrar_categoria', { p_id: 1, p_nombre: 'Nada' }], ['admin_quitar_categoria', { p_id: 1 }]]) assert.match(rpc(f, { p_token: tokenBerta, ...a }).body, /Solo un administrador/);
assert.match(rpc('crear_tipo', { p_token: 'x', p_categoria_id: 1, p_nombre: 'Nada' }).body, /P0401/);
assert.match(rpc('crear_categoria', { p_token: 'x', p_nombre: 'Nada', p_tipo: 'Nada' }).body, /P0401/);
assert.equal(JSON.parse(rpc('ver_avisos', { p_token: tokenBerta }).body).pendientes, 0);
await pagina.getByLabel('Mi perfil').click(); await pulsar('Cerrar sesión'); await entrar('Ana Admin', '1111');
// Avisos: a Ana le constan los de Berta; a Berta no le contaban los suyos
await espera('1 de 8'); for (let i = 0; i < 7; i++) { await pulsar('Siguiente'); await dentro(); } await pulsar('Empezar');
await pagina.getByLabel(/^Avisos, \d+ sin leer$/).click(); await espera('Berta Pérez Gil'); await espera('Cambios: qué ofrece, contactos'); await espera('En la categoría Suministros'); await espera('Primer tipo: Música'); await pagina.waitForTimeout(400); await foto('15-avisos');
await v.getByRole('button', { name: 'Flores de prueba' }).click(); await v.getByText('Lo apuntó Berta').waitFor(); await pulsar('Cerrar');
await pagina.getByLabel('Avisos', { exact: true }).waitFor(); await Promise.all([pagina.waitForResponse(/ver_avisos/), pagina.reload()]); await pagina.waitForFunction(() => ultimoAviso !== null); await espera('Descargar'); await pagina.getByLabel('Avisos', { exact: true }).waitFor();
// Llega uno nuevo con la página abierta: avisa, cuenta y actualiza la lista sin perder lo que se escribe
await pagina.getByLabel('Buscar').fill('de prueba');
const datosFlores = { nombre: 'Aviso de prueba', tipos: [1], centros: [1], contactos: [] };
// La sesión de Berta se cerró arriba: vuelve a entrar desde otro sitio
const otraBerta = JSON.parse(rpc('entrar', { p_nombre: 'Berta Pérez Gil', p_pin: '2222' }).body).token;
const idNuevo = JSON.parse(rpc('guardar_proveedor', { p_token: otraBerta, p_id: null, p_version: null, p_datos: datosFlores }).body);
await pagina.evaluate(() => mirarAvisos()); await espera('Berta Pérez Gil añadió el proveedor Aviso de prueba'); await pagina.getByLabel('Avisos, 1 sin leer').waitFor();
await pagina.getByRole('button', { name: 'Aviso de prueba' }).waitFor(); assert.equal(await pagina.getByLabel('Buscar').inputValue(), 'de prueba'); await pagina.getByLabel('Buscar').fill('');
// Guardar sin cambiar nada no avisa; una carga por SQL tampoco
const version = psql(BD, `select to_json(actualizado_en) #>> '{}' from privado.proveedores where id = '${idNuevo}'`), cuantos = () => psql(BD, 'select count(*) from privado.avisos'), habia = cuantos();
assert.equal(rpc('guardar_proveedor', { p_token: otraBerta, p_id: idNuevo, p_version: version, p_datos: datosFlores }).status, 200);
psql(BD, `insert into privado.proveedores (nombre) values ('Cargado por SQL')`); assert.equal(cuantos(), habia);
psql(BD, `delete from privado.proveedores where nombre in ('Cargado por SQL', 'Aviso de prueba')`); await pagina.reload(); await espera('5 proveedores');
await pulsar('Equipo'); await espera(codigo); await foto('6-equipo');
await pagina.locator('.persona', { hasText: 'Berta' }).getByText('PIN nuevo').click(); await pulsar('Crear PIN provisional'); await espera('PIN provisional de');
const provisional = await pagina.locator('.codigo').textContent(); assert.match(provisional, /^\d{4}$/); await pulsar('Cerrar');
assert.ok(JSON.parse(rpc('entrar', { p_nombre: 'Berta Pérez Gil', p_pin: provisional }).body).token);
await pulsar('Equipo'); await pagina.getByLabel('Código nuevo').fill('nuevo-1'); await pulsar('Cambiar código'); await espera('Código cambiado'); await espera('nuevo-1');
await pagina.locator('.persona', { hasText: 'Berta' }).getByText('Eliminar').click(); await pulsar('Eliminar cuenta'); await espera('1 persona'); await pulsar('Cerrar');
await espera('5 proveedores');
await abrirFicha('Red de prueba'); await pulsar('Eliminar'); await pulsar('Eliminar proveedor'); await espera('4 proveedores');
assert.equal(psql(BD, `select accion || ' ' || titulo from privado.avisos order by id desc limit 1`), 'baja Red de prueba');

// Tipos y centros
await pulsar('Tipos y centros'); await v.getByText('Centros (10)').click(); await foto('8-listas');
await pagina.getByLabel('Añadir a Centros').fill('Centro de prueba'); await v.locator('details[open]').getByRole('button', { name: 'Añadir', exact: true }).click(); await espera('Centros (11)');
await pagina.getByLabel('Añadir a Centros').fill('centro de  PRUEBA'); await v.locator('details[open]').getByRole('button', { name: 'Añadir', exact: true }).click(); await espera('ya está en la lista');
await pagina.getByLabel('Cambiar nombre de Centro de prueba').click(); await v.locator('li').getByRole('textbox').fill('Centro renombrado'); await pulsar('Guardar');
await pagina.getByLabel('Quitar Centro renombrado').click(); await espera('Centros (10)');
await pagina.getByLabel('Quitar Villa Dolce Vita').click(); await espera('hay proveedores que lo tienen marcado');
await v.getByText('Eventos (1)').click(); await v.locator('details[open]').getByText('Quitar la categoría entera').last().click(); await espera('hay proveedores en esta categoría');
await v.getByLabel('Nombre de la categoría Eventos').fill('Fiestas'); await v.locator('details[open]').getByText('Cambiar nombre de la categoría').last().click(); await v.getByText('Fiestas (1)').waitFor(); await pulsar('Cerrar');
assert.match(rpc('admin_guardar_opcion', { p_token: 'x', p_categoria_id: null, p_id: null, p_nombre: 'Nada' }).body, /P0401/);
assert.match(rpc('admin_quitar_opcion', { p_token: 'x', p_categoria_id: null, p_id: 1 }).body, /P0401/);

// Diez códigos erróneos cierran las altas, también con el código bueno
const registro = c => rpc('registrarse', { p_codigo: c, p_nombre: 'Intruso X', p_puesto: 'Nada', p_pin: '1234' }).body;
for (let i = 0; i < 10; i++) assert.match(registro('0000'), /código de empresa/);
assert.match(registro('nuevo-1'), /altas están cerradas/);

// Bloqueo tras 5 fallos, incluso con el PIN bueno; y sesión caducada
for (let i = 0; i < 5; i++) assert.match(rpc('entrar', { p_nombre: 'Ana Admin', p_pin: '0000' }).body, /no son correctos/);
assert.match(rpc('entrar', { p_nombre: 'Ana Admin', p_pin: '1111' }).body, /Demasiados intentos/);
assert.ok(await pagina.evaluate(() => [...document.querySelectorAll('main, main *')].every(e => [...e.childNodes].every(n => n.data !== '0'))), 'cero suelto');
await pagina.setViewportSize({ width: 390, height: 844 }); await foto('7-movil');
await pulsar('Cómo funciona'); for (let i = 0; i < 7; i++) { await dentro(); await pulsar('Siguiente'); } await dentro(); await pagina.waitForTimeout(350); await foto('16-movil-tutorial'); await pulsar('Empezar');
assert.ok(await pagina.evaluate(() => document.documentElement.scrollWidth <= innerWidth), 'desborda en móvil');
psql(BD, `update privado.sesiones set caduca_en = now() - interval '1 minute'`);
await pagina.reload(); await espera('ha caducado');

assert.deepEqual(errores, []);
await navegador.close();
psql('postgres', `drop database ${BD}`);
console.log('Todo correcto');
