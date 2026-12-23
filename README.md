# Registro de proveedores

Web para que el personal de la cadena apunte y consulte los proveedores.

- `index.html`: la web completa (HTML, CSS y JS en un solo archivo). Se conecta a Supabase con la clave pública.
- `supabase/`: scripts SQL numerados, en el orden en que se ejecutan.
- `pruebas/`: prueba completa con una base de datos local. Uso: `node pruebas/prueba.mjs` (necesita PostgreSQL y Playwright).

Todo el personal puede añadir tipos y categorías desde el formulario. El administrador los renombra y los quita, y gestiona los centros, en "Tipos y centros".

## Acceso

Los datos no son públicos aunque la web lo sea: las tablas están en un esquema privado y solo se llega a ellas con una sesión iniciada.
Cada persona crea su cuenta con el código de empresa, que el administrador ve y puede cambiar en "Equipo", y entra con su nombre y un PIN de 4 cifras.

El primer administrador se crea a mano en el SQL Editor de Supabase. No guardes el PIN ni el código de empresa en este repositorio:

```sql
insert into privado.usuarios (nombre, puesto, pin_hash, es_admin)
values ('Nombre Apellido', 'Puesto', privado.hash_pin('****'), true);
```
