-- =====================================================================
--  LAS FLORES · SISTEMA DE CAFETINES
--  Archivo 1 de 2: ESTRUCTURA (tablas, vistas, funciones y seguridad)
--
--  Cómo usar:
--    1. Supabase → SQL Editor → New query
--    2. Pegar TODO este archivo y presionar RUN
--    3. Luego ejecutar 02_datos.sql
--
--  El script se puede volver a ejecutar: borra y recrea todo
--  (¡OJO! borra también los datos si ya existían).
-- =====================================================================

create extension if not exists pgcrypto with schema extensions;

-- ---------------------------------------------------------------------
-- Limpieza (permite re-ejecutar el script)
-- ---------------------------------------------------------------------
drop view if exists v_ventas_diarias cascade;
drop function if exists fn_abrir_caja(bigint, int, bigint);
drop function if exists fn_cambiar_precio(bigint, numeric, bigint);
drop function if exists fn_registrar_conteo(bigint, int, bigint, text);
drop function if exists fn_registrar_ingreso(bigint, int, int, numeric, bigint, date, text);
drop function if exists fn_registrar_ingreso(bigint, int, int, int, numeric, bigint, date, text);
drop function if exists fn_ajustar_stock(bigint, int, int, tipo_movimiento, bigint, text);
drop function if exists fn_ajustar_stock(bigint, int, tipo_movimiento, bigint, text);
drop view if exists v_stock cascade;
drop table if exists ia_equivalencias cascade;
drop table if exists ia_documentos cascade;
drop table if exists configuracion cascade;
drop table if exists pedidos cascade;
drop table if exists reposicion_items cascade;
drop table if exists conteo_items cascade;
drop table if exists conteos cascade;
drop table if exists reportes_mensuales cascade;
drop table if exists reposiciones cascade;
drop table if exists envios cascade;
drop table if exists inventario_items cascade;
drop table if exists inventarios cascade;
drop table if exists yape_dia cascade;
drop table if exists yape_recibido cascade;
drop table if exists cierres_dia cascade;
drop function if exists fn_recibir_envio(bigint, int, text, bigint);
drop table if exists historial_precios cascade;
drop table if exists movimientos cascade;
drop table if exists producto_colegio cascade;
drop table if exists productos cascade;
drop table if exists categorias cascade;
drop table if exists usuarios cascade;
drop table if exists colegios cascade;
drop type if exists rol_usuario cascade;
drop type if exists tipo_presentacion cascade;
drop type if exists tipo_movimiento cascade;

-- ---------------------------------------------------------------------
-- Tipos
-- ---------------------------------------------------------------------

create type tipo_presentacion as enum ('UNIDAD', 'CAJA', 'PAQUETE', 'BOLSA', 'OTRO', 'BALDE', 'TAPER', 'LITRO');

-- INGRESO   : logística entrega mercadería al colegio (suma stock)
-- VENTA     : unidades vendidas (se calcula sola cuando el personal cuenta su stock)
-- AJUSTE    : corrección manual del stock (+ o -)
-- MERMA     : producto vencido, malogrado o perdido (resta stock)
create type tipo_movimiento as enum ('INGRESO', 'VENTA', 'AJUSTE', 'MERMA');

-- ---------------------------------------------------------------------
-- Fecha de hoy en Perú
-- ---------------------------------------------------------------------
create or replace function fn_hoy() returns date
language sql stable as $$
  select (now() at time zone 'America/Lima')::date;
$$;

-- ---------------------------------------------------------------------
-- COLEGIOS (sedes). El sistema crece agregando filas aquí.
-- ---------------------------------------------------------------------
create table colegios (
  id          bigint generated always as identity primary key,
  codigo      text not null unique,
  nombre      text not null,
  direccion   text,
  responsable text,
  activo      boolean not null default true,
  created_at  timestamptz not null default now()
);

-- ---------------------------------------------------------------------
-- USUARIOS del sistema. El inicio de sesión lo maneja Supabase Auth: cada
-- usuario tiene un correo interno (auth_id = auth.users.id). Ver
-- scripts/usuarios-a-supabase-auth.mjs para crear las cuentas.
-- ---------------------------------------------------------------------
create table usuarios (
  id             bigint generated always as identity primary key,
  usuario        text not null,
  nombre         text not null,
  -- Solo para pasar las cuentas a Supabase Auth (que guarda la contraseña desde entonces)
  password_hash  text,
  auth_id        uuid,
  email          text,
  rol            text not null check (rol in ('ADMIN', 'LOGISTICA', 'PERSONAL', 'COCINA')),
  colegio_id     bigint references colegios(id) on delete restrict,
  activo         boolean not null default true,
  ultimo_acceso  timestamptz,
  created_at     timestamptz not null default now(),
  constraint personal_requiere_colegio check (rol <> 'PERSONAL' or colegio_id is not null)
);
create unique index usuarios_usuario_unico on usuarios (lower(usuario));
create unique index usuarios_auth_id_unico on usuarios (auth_id) where auth_id is not null;
create unique index usuarios_email_unico on usuarios (lower(email)) where email is not null;

-- ---------------------------------------------------------------------
-- CATÁLOGO GENERAL
-- ---------------------------------------------------------------------
create table categorias (
  id      bigint generated always as identity primary key,
  nombre  text not null unique,
  orden   int not null default 0
);

create table productos (
  id            bigint generated always as identity primary key,
  nombre        text not null,
  categoria_id  bigint references categorias(id) on delete set null,
  -- perecible = se prepara y se vende en el día (empanadas, jugos...). Lo que sobra se registra como merma.
  perecible     boolean not null default false,
  -- true = lo envía la cocina (sale en su panel), sea del día o no (diario, interdiario o semanal)
  de_cocina     boolean not null default true,
  activo        boolean not null default true,
  created_at    timestamptz not null default now(),
  -- Acompañante (salsas): la cocina lo manda y el colegio lo recibe solo para el registro.
  -- No se vende, no lleva precio ni stock y no se cuenta; sí se puede pedir en Reposición.
  acompanante   boolean not null default false,
  -- Lo creó el personal (inventario de arranque): administración debe completar costo y cómo se compra
  por_revisar   boolean not null default false,
  -- Lo prepara el mismo personal (hot dog, cancha): al contar pregunta cuánto preparó.
  -- Es aparte de "del día": puede prepararse y guardarse para el día siguiente.
  prepara_personal boolean not null default false,
  -- Lo que manda la cocina es insumo (hot dog): se recibe para el registro, no entra al stock.
  -- Lo que se vende es lo que prepara el personal.
  envio_insumo  boolean not null default false
);
create unique index productos_nombre_unico on productos (lower(nombre));

-- ---------------------------------------------------------------------
-- PRODUCTO POR COLEGIO = la hoja "CONTROL" de cada colegio
--   presentacion / unidades_por_presentacion → "UNIDAD POR CAJA/PAQUETE" (referencia para costos y entregas)
--   stock_unidades                           → TOTAL de unidades en el cafetín (el personal lo cuenta)
--   costo_presentacion                       → "PRECIO POR CAJA/PAQUETE"
--   precio_venta                             → "PRECIO DE VENTA UNIDAD"        (lo edita el personal)
-- ---------------------------------------------------------------------
create table producto_colegio (
  id                         bigint generated always as identity primary key,
  colegio_id                 bigint not null references colegios(id) on delete cascade,
  producto_id                bigint not null references productos(id) on delete cascade,
  presentacion               tipo_presentacion not null default 'UNIDAD',
  unidades_por_presentacion  int not null default 1 check (unidades_por_presentacion > 0),
  stock_unidades             int not null default 0 check (stock_unidades >= 0),
  ultimo_conteo              timestamptz,   -- última vez que el personal contó este producto
  arranque_at                timestamptz,   -- cuándo se registró en el inventario de arranque (null = falta)
  costo_presentacion         numeric(10,2) not null default 0 check (costo_presentacion >= 0),
  precio_venta               numeric(10,2) not null default 0 check (precio_venta >= 0),
  -- En descuento: el precio de siempre (para volver a él). null = precio normal
  precio_normal              numeric(10,2) check (precio_normal >= 0),
  stock_minimo               int not null default 5 check (stock_minimo >= 0),
  activo                     boolean not null default true,
  observacion                text,
  updated_at                 timestamptz not null default now(),
  updated_by                 bigint references usuarios(id) on delete set null,
  unique (colegio_id, producto_id)
);

-- ---------------------------------------------------------------------
-- MOVIMIENTOS: historial de todo lo que pasa con el stock
--   cantidad      : unidades del movimiento (VENTA negativa = corrección de una venta mal contada)
--   efecto_stock  : cuánto cambió el stock total en unidades (+ entra, - sale)
--   cajas / unidades_por_caja : detalle de una entrega (ej. 4 paquetes de 24 + 5 sueltas)
-- ---------------------------------------------------------------------
create table movimientos (
  id               bigint generated always as identity primary key,
  fecha            date not null default fn_hoy(),
  colegio_id       bigint not null references colegios(id) on delete cascade,
  producto_id      bigint not null references productos(id) on delete cascade,
  tipo             tipo_movimiento not null,
  cantidad         int not null default 0,
  cajas            int not null default 0,      -- cajas/paquetes entregados (solo referencia)
  unidades_por_caja int,                        -- unidades que traía cada caja entregada
  efecto_stock     int not null default 0,
  precio_unitario  numeric(10,2) not null default 0,
  -- Venta con descuento: el precio normal de ese momento (null = vendido a precio normal)
  precio_normal    numeric(10,2),
  costo_unitario   numeric(12,4) not null default 0,
  monto            numeric(12,2) not null default 0,
  stock_resultante int,
  usuario_id       bigint references usuarios(id) on delete set null,
  observacion      text,
  created_at       timestamptz not null default now()
);
create index movimientos_colegio_fecha on movimientos (colegio_id, fecha);
create index movimientos_producto on movimientos (producto_id);
create index movimientos_tipo_fecha on movimientos (tipo, fecha);

-- ---------------------------------------------------------------------
-- HISTORIAL DE PRECIOS DE VENTA
-- ---------------------------------------------------------------------
create table historial_precios (
  id                   bigint generated always as identity primary key,
  producto_colegio_id  bigint not null references producto_colegio(id) on delete cascade,
  precio_anterior      numeric(10,2) not null,
  precio_nuevo         numeric(10,2) not null,
  -- true = fue un descuento (por unos días); false = cambio de precio normal
  descuento            boolean not null default false,
  usuario_id           bigint references usuarios(id) on delete set null,
  created_at           timestamptz not null default now()
);

-- ---------------------------------------------------------------------
-- CIERRE DEL DÍA: el personal confirma que terminó de registrar
-- ---------------------------------------------------------------------
create table cierres_dia (
  id            bigint generated always as identity primary key,
  colegio_id    bigint not null references colegios(id) on delete cascade,
  fecha         date not null default fn_hoy(),
  usuario_id    bigint references usuarios(id) on delete set null,
  total_ventas  numeric(12,2) not null default 0,
  unidades      int not null default 0,
  observacion   text,
  -- Caja del día: lo que el personal tiene en efectivo y por qué no cuadra
  monto_fisico  numeric(12,2),
  motivo        text,
  created_at    timestamptz not null default now(),
  unique (colegio_id, fecha)
);

-- Yape del día de cada colegio: lo anota administración (puede ser días después).
-- Se suma al efectivo de la caja para el total cobrado del día.
-- Inventario físico: administración lo activa para un colegio y una fecha; ese día el personal
-- revisa lo que hay de verdad en su almacén (uno por colegio y día)
create table if not exists inventarios (
  id          bigint generated always as identity primary key,
  colegio_id  bigint not null references colegios(id) on delete cascade,
  fecha       date not null default fn_hoy(),
  -- Quién lo hizo (personal) y quién lo activó (administración)
  usuario_id  bigint references usuarios(id) on delete set null,
  activado_por bigint references usuarios(id) on delete set null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  unique (colegio_id, fecha)
);

-- Cada producto revisado: lo que decía el sistema, lo que había y a cuánto se valoriza la diferencia
create table if not exists inventario_items (
  id                  bigint generated always as identity primary key,
  inventario_id       bigint not null references inventarios(id) on delete cascade,
  producto_colegio_id bigint not null references producto_colegio(id) on delete cascade,
  producto_id         bigint not null references productos(id) on delete cascade,
  sistema             int not null,
  contado             int not null check (contado >= 0),
  costo_unitario      numeric(12,4) not null default 0,
  precio              numeric(10,2) not null default 0,
  usuario_id          bigint references usuarios(id) on delete set null,
  updated_at          timestamptz not null default now(),
  unique (inventario_id, producto_colegio_id)
);
create index if not exists inventario_items_inventario on inventario_items (inventario_id);

create table if not exists yape_dia (
  id           bigint generated always as identity primary key,
  colegio_id   bigint not null references colegios(id) on delete cascade,
  -- El día de la venta (administración lo puede anotar días después)
  fecha        date not null,
  monto        numeric(12,2) not null check (monto > 0),
  usuario_id   bigint references usuarios(id) on delete set null,
  updated_at   timestamptz not null default now(),
  unique (colegio_id, fecha)
);

-- ---------------------------------------------------------------------
-- ENVÍOS DE COCINA: productos del día que la cocina manda a cada colegio.
-- No suman stock hasta que el personal los recibe (conforme u observado).
-- ---------------------------------------------------------------------
create table if not exists envios (
  id                  bigint generated always as identity primary key,
  fecha               date not null default fn_hoy(),
  colegio_id          bigint not null references colegios(id) on delete cascade,
  producto_id         bigint references productos(id) on delete cascade,
  producto_colegio_id bigint references producto_colegio(id) on delete cascade,
  cantidad_enviada    int not null check (cantidad_enviada > 0),
  cantidad_recibida   int check (cantidad_recibida >= 0),
  estado              text not null default 'PENDIENTE'
                      check (estado in ('PENDIENTE', 'CONFORME', 'OBSERVADO', 'ANULADO')),
  motivo              text,
  enviado_por         bigint references usuarios(id) on delete set null,
  created_at          timestamptz not null default now(),
  recibido_por        bigint references usuarios(id) on delete set null,
  recibido_at         timestamptz,
  -- COCINA = productos del día · LOGISTICA = entrega semanal (sube stock al recibirla)
  origen              text not null default 'COCINA' check (origen in ('COCINA', 'LOGISTICA')),
  -- Productos que salieron juntos comparten lote
  lote                uuid,
  -- Solo entregas de logística: cómo vienen y su costo
  cajas               int not null default 0,
  unidades_por_caja   int,
  unidades_sueltas    int not null default 0,
  costo_presentacion  numeric(10,2),
  observacion         text,
  -- Correcciones de logística (fecha, antes → después y motivo)
  correccion          text,
  -- Fuera de catálogo (de una reposición): sin producto, solo su nombre. Se recibe, pero no entra al stock.
  nombre              text,
  reposicion_item_id  bigint,
  constraint envios_cajas_check check (cajas >= 0 and unidades_sueltas >= 0),
  constraint envios_producto_o_nombre check (producto_colegio_id is not null or nombre is not null)
);
create index if not exists envios_origen on envios (origen, estado);
create index if not exists envios_colegio_estado on envios (colegio_id, estado);
create index if not exists envios_fecha on envios (fecha);

-- ---------------------------------------------------------------------
-- REPOSICIONES: una lista de pedido de un cafetín
--   POR_APROBAR → APROBADA → EN_COMPRA → COMPRADA   (todo lo hace logística)
--              ↘ RECHAZADA (no aprobada)      · ANULADA (la anuló el personal)
-- ---------------------------------------------------------------------
create table if not exists reposiciones (
  id             bigint generated always as identity primary key,
  codigo         text generated always as ('REP-' || lpad(id::text, 4, '0')) stored,
  colegio_id     bigint not null references colegios(id) on delete cascade,
  estado         text not null default 'POR_APROBAR'
                 constraint reposiciones_estado_check
                 check (estado in ('POR_APROBAR', 'APROBADA', 'RECHAZADA', 'EN_COMPRA', 'COMPRADA', 'ANULADA')),
  nota           text,
  pedido_por     bigint references usuarios(id) on delete set null,
  created_at     timestamptz not null default now(),
  revisado_por   bigint references usuarios(id) on delete set null,
  revisado_at    timestamptz,
  motivo_rechazo text,
  compra_por     bigint references usuarios(id) on delete set null,
  compra_at      timestamptz,
  comprado_por   bigint references usuarios(id) on delete set null,
  comprado_at    timestamptz
);
create index if not exists reposiciones_estado on reposiciones (estado, colegio_id);
create index if not exists reposiciones_fecha on reposiciones (created_at desc);

-- Cada producto de la lista: del catálogo (producto_id) o escrito a mano (fuera de catálogo)
create table if not exists reposicion_items (
  id                bigint generated always as identity primary key,
  reposicion_id     bigint not null references reposiciones(id) on delete cascade,
  producto_id       bigint references productos(id) on delete set null,
  nombre            text not null check (length(trim(nombre)) > 0),
  cantidad          int not null check (cantidad > 0),
  unidad            text not null check (unidad in ('UNIDAD', 'PAQUETE', 'CAJA', 'BOLSA', 'DOCENA', 'KILO')),
  -- Lo decide administración al revisar
  quitado           boolean not null default false,
  cantidad_aprobada int check (cantidad_aprobada > 0),
  orden             int not null default 0,
  -- Fuera de catálogo: lo que pagó logística (se descuenta de la ganancia del mes de costo_fecha)
  costo             numeric(10,2) constraint reposicion_items_costo_check check (costo is null or costo >= 0),
  costo_fecha       date,
  costo_por         bigint references usuarios(id) on delete set null,
  -- Cómo se compró (igual que una entrega): N cajas de X unidades + Y sueltas, a tanto la caja
  presentacion      text,
  cajas             int,
  unidades_por_caja int,
  sueltas           int,
  costo_presentacion numeric(10,2),
  -- Ya salió en una entrega (lo demás sigue pendiente y se puede volver a jalar)
  entregado_at      timestamptz
);
create index if not exists reposicion_items_reposicion on reposicion_items (reposicion_id);

-- ---------------------------------------------------------------------
-- CONTEOS POR FECHA: cada "Guardar conteo" queda en el conteo del día
-- (productos del día) o de la semana (fecha = lunes), por colegio
-- ---------------------------------------------------------------------
create table if not exists conteos (
  id          bigint generated always as identity primary key,
  colegio_id  bigint not null references colegios(id) on delete cascade,
  tipo        text not null check (tipo in ('DIA', 'SEMANA')),
  -- DIA: el día del conteo · SEMANA: el lunes de esa semana
  fecha       date not null,
  usuario_id  bigint references usuarios(id) on delete set null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  unique (colegio_id, tipo, fecha)
);
create index if not exists conteos_fecha on conteos (tipo, fecha desc);

create table if not exists conteo_items (
  id                  bigint generated always as identity primary key,
  conteo_id           bigint not null references conteos(id) on delete cascade,
  producto_colegio_id bigint not null references producto_colegio(id) on delete cascade,
  producto_id         bigint not null references productos(id) on delete cascade,
  habia               int not null,
  quedan              int not null,
  -- Si corrigen el mismo día se acumula (una corrección puede restar ventas)
  vendido             int not null default 0,
  ajuste              int not null default 0,
  precio              numeric(10,2) not null default 0,
  monto               numeric(12,2) not null default 0,
  sobrante            int not null default 0,
  motivo              text,
  usuario_id          bigint references usuarios(id) on delete set null,
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now(),
  unique (conteo_id, producto_colegio_id)
);
create index if not exists conteo_items_conteo on conteo_items (conteo_id);

-- ---------------------------------------------------------------------
-- REPORTE MENSUAL: el del mes que cerró queda guardado (historial)
-- ---------------------------------------------------------------------
create table if not exists reportes_mensuales (
  id           bigint generated always as identity primary key,
  mes          text not null unique check (mes ~ '^\d{4}-\d{2}$'),   -- '2026-10'
  datos        jsonb not null,                                      -- cifras del reporte
  automatico   boolean not null default true,                       -- false = lo volvió a generar una persona
  generado_por bigint references usuarios(id) on delete set null,
  generado_at  timestamptz not null default now()
);

-- =====================================================================
-- VISTAS (los cálculos que antes hacían las fórmulas de Excel)
-- =====================================================================

-- Stock actual por colegio (todo en unidades) con los cálculos de la hoja CONTROL
create view v_stock with (security_invoker = true) as
select
  pc.id,
  pc.colegio_id,
  col.nombre                           as colegio,
  pc.producto_id,
  p.nombre                             as producto,
  p.categoria_id,
  cat.nombre                           as categoria,
  pc.presentacion,
  pc.unidades_por_presentacion,
  pc.stock_unidades                                                                  as total_unidades,
  pc.costo_presentacion,
  round(pc.costo_presentacion / pc.unidades_por_presentacion, 4)                     as costo_unitario,
  pc.precio_venta,
  round(pc.precio_venta - pc.costo_presentacion / pc.unidades_por_presentacion, 4)   as ganancia_unitaria,
  case when pc.precio_venta > 0
       then round((pc.precio_venta - pc.costo_presentacion / pc.unidades_por_presentacion) / pc.precio_venta * 100, 1)
  end                                                                                as margen_pct,
  round(pc.stock_unidades * pc.precio_venta, 2)                                      as valor_venta_stock,
  round(pc.stock_unidades * pc.costo_presentacion / pc.unidades_por_presentacion, 2) as valor_costo_stock,
  pc.stock_minimo,
  pc.stock_unidades <= pc.stock_minimo                                               as stock_bajo,
  pc.activo,
  p.activo                             as producto_activo,
  col.activo                           as colegio_activo,
  pc.observacion,
  pc.updated_at,
  p.perecible,
  pc.ultimo_conteo
from producto_colegio pc
join productos p   on p.id = pc.producto_id
join colegios col  on col.id = pc.colegio_id
left join categorias cat on cat.id = p.categoria_id;

-- Ventas por día y producto (equivale a la hoja INVENTARIO)
create view v_ventas_diarias with (security_invoker = true) as
select
  m.colegio_id,
  m.producto_id,
  m.fecha,
  sum(m.cantidad)::int                              as unidades,
  sum(m.monto)                                      as monto,
  round(sum(m.cantidad * m.costo_unitario), 2)      as costo,
  round(sum(m.monto) - sum(m.cantidad * m.costo_unitario), 2) as ganancia
from movimientos m
where m.tipo = 'VENTA'
group by m.colegio_id, m.producto_id, m.fecha;

-- =====================================================================
-- FUNCIONES DE NEGOCIO (todo se hace en una sola transacción)
-- =====================================================================

-- ---------------------------------------------------------------------
-- El personal cuenta TODAS las unidades que quedan en el cafetín
-- (sueltas + las que estén en cajas/paquetes cerrados).
-- La diferencia con lo registrado = lo que se vendió.
-- Si el conteo es MAYOR (se equivocó antes), primero corrige la venta
-- de hoy y el resto lo registra como AJUSTE.
-- ---------------------------------------------------------------------
create or replace function fn_registrar_conteo(
  p_producto_colegio_id bigint,
  p_unidades            int,
  p_usuario_id          bigint,
  p_observacion         text default null
) returns jsonb
language plpgsql set search_path = public as $$
declare
  r            producto_colegio;
  v_dif        int;
  v_costo      numeric(12,4);
  v_vendido    int;
  v_corrige    int;
  v_resto      int;
begin
  if p_unidades is null or p_unidades < 0 then
    raise exception 'La cantidad no puede ser negativa';
  end if;

  select * into r from producto_colegio where id = p_producto_colegio_id for update;
  if not found then raise exception 'Producto no encontrado'; end if;

  v_dif := r.stock_unidades - p_unidades;   -- positivo = vendido
  if v_dif = 0 then
    -- Coincide: no hubo ventas, pero queda constancia de que se contó
    update producto_colegio set ultimo_conteo = now() where id = r.id;
    return jsonb_build_object('vendido', 0, 'ajuste', 0);
  end if;

  v_costo := r.costo_presentacion / r.unidades_por_presentacion;

  update producto_colegio
     set stock_unidades = p_unidades, ultimo_conteo = now(), updated_at = now(), updated_by = p_usuario_id
   where id = r.id;

  if v_dif > 0 then
    insert into movimientos (colegio_id, producto_id, tipo, cantidad, efecto_stock, precio_unitario, precio_normal,
                             costo_unitario, monto, stock_resultante, usuario_id, observacion)
    values (r.colegio_id, r.producto_id, 'VENTA', v_dif, -v_dif, r.precio_venta, r.precio_normal,
            v_costo, v_dif * r.precio_venta, p_unidades, p_usuario_id, p_observacion);
    return jsonb_build_object('vendido', v_dif, 'ajuste', 0);
  end if;

  -- El conteo subió: corregir primero lo vendido hoy
  select coalesce(sum(cantidad), 0) into v_vendido
    from movimientos
   where colegio_id = r.colegio_id and producto_id = r.producto_id
     and tipo = 'VENTA' and fecha = fn_hoy();

  v_corrige := least(-v_dif, greatest(v_vendido, 0));
  v_resto   := -v_dif - v_corrige;

  if v_corrige > 0 then
    insert into movimientos (colegio_id, producto_id, tipo, cantidad, efecto_stock, precio_unitario, precio_normal,
                             costo_unitario, monto, stock_resultante, usuario_id, observacion)
    values (r.colegio_id, r.producto_id, 'VENTA', -v_corrige, v_corrige, r.precio_venta, r.precio_normal,
            v_costo, -v_corrige * r.precio_venta, p_unidades, p_usuario_id,
            coalesce(p_observacion, 'Corrección de conteo'));
  end if;

  if v_resto > 0 then
    insert into movimientos (colegio_id, producto_id, tipo, cantidad, efecto_stock, costo_unitario,
                             stock_resultante, usuario_id, observacion)
    values (r.colegio_id, r.producto_id, 'AJUSTE', v_resto, v_resto, v_costo, p_unidades, p_usuario_id,
            coalesce(p_observacion, 'El conteo del personal fue mayor al stock registrado'));
  end if;

  return jsonb_build_object('vendido', -v_corrige, 'ajuste', v_resto);
end $$;

-- ---------------------------------------------------------------------
-- Cambiar precio de venta (queda en el historial)
-- ---------------------------------------------------------------------
create or replace function fn_cambiar_precio(
  p_producto_colegio_id bigint,
  p_precio              numeric,
  p_usuario_id          bigint,
  p_descuento           boolean default false
) returns void
language plpgsql set search_path = public as $$
declare
  r producto_colegio;
  v_normal numeric(10,2);
begin
  if p_precio is null or p_precio < 0 then raise exception 'Precio inválido'; end if;

  select * into r from producto_colegio where id = p_producto_colegio_id for update;
  if not found then raise exception 'Producto no encontrado'; end if;

  -- Descuento: se guarda el precio de siempre (si ya estaba en descuento, se mantiene el normal de antes).
  -- Precio normal: se quita la marca de descuento.
  v_normal := case when coalesce(p_descuento, false) then coalesce(r.precio_normal, r.precio_venta) else null end;
  -- Un "descuento" igual o mayor al precio normal no es descuento
  if v_normal is not null and round(p_precio, 2) >= v_normal then v_normal := null; end if;

  if r.precio_venta = round(p_precio, 2) and r.precio_normal is not distinct from v_normal then return; end if;

  update producto_colegio
     set precio_venta = round(p_precio, 2), precio_normal = v_normal, updated_at = now(), updated_by = p_usuario_id
   where id = p_producto_colegio_id;

  if r.precio_venta <> round(p_precio, 2) then
    insert into historial_precios (producto_colegio_id, precio_anterior, precio_nuevo, descuento, usuario_id)
    values (p_producto_colegio_id, r.precio_venta, round(p_precio, 2), v_normal is not null, p_usuario_id);
  end if;
end $$;

-- ---------------------------------------------------------------------
-- Entrega de mercadería a un colegio (logística o el personal con "Recibí").
-- Se declara claro: N cajas/paquetes de X unidades + Y unidades sueltas.
-- El stock sube en unidades; las cajas quedan solo como referencia en el historial.
-- ---------------------------------------------------------------------
create or replace function fn_registrar_ingreso(
  p_producto_colegio_id bigint,
  p_cajas               int,
  p_unidades_por_caja   int,
  p_unidades_sueltas    int,
  p_costo_presentacion  numeric,
  p_usuario_id          bigint,
  p_fecha               date default null,
  p_observacion         text default null
) returns void
language plpgsql set search_path = public as $$
declare
  r        producto_colegio;
  v_upc    int;
  v_costo  numeric(10,2);
  v_unid   int;
begin
  p_cajas := coalesce(p_cajas, 0);
  p_unidades_sueltas := coalesce(p_unidades_sueltas, 0);
  if p_cajas < 0 or p_unidades_sueltas < 0 or (p_cajas = 0 and p_unidades_sueltas = 0) then
    raise exception 'Indique cuántas cajas o unidades se entregan';
  end if;

  select * into r from producto_colegio where id = p_producto_colegio_id for update;
  if not found then raise exception 'Producto no encontrado'; end if;

  v_upc := coalesce(nullif(p_unidades_por_caja, 0), r.unidades_por_presentacion);
  if v_upc < 1 then raise exception 'Las unidades por caja/paquete deben ser 1 o más'; end if;
  -- Sin costo nuevo: se mantiene el costo por UNIDAD aunque cambie el tamaño de la caja
  v_costo := coalesce(p_costo_presentacion, round(r.costo_presentacion / r.unidades_por_presentacion * v_upc, 2));
  v_unid  := p_cajas * v_upc + p_unidades_sueltas;

  update producto_colegio
     set stock_unidades            = stock_unidades + v_unid,
         -- si llegaron cajas, se actualiza cuántas unidades trae cada una
         unidades_por_presentacion = case when p_cajas > 0 then v_upc else unidades_por_presentacion end,
         costo_presentacion        = v_costo,
         updated_at = now(), updated_by = p_usuario_id
   where id = r.id;

  insert into movimientos (fecha, colegio_id, producto_id, tipo, cantidad, cajas, unidades_por_caja, efecto_stock,
                           precio_unitario, costo_unitario, monto, stock_resultante, usuario_id, observacion)
  values (coalesce(p_fecha, fn_hoy()), r.colegio_id, r.producto_id, 'INGRESO', v_unid, p_cajas,
          case when p_cajas > 0 then v_upc end, v_unid,
          v_costo, v_costo / v_upc, round(v_unid * v_costo / v_upc, 2),
          r.stock_unidades + v_unid, p_usuario_id, p_observacion);
end $$;

-- ---------------------------------------------------------------------
-- Ajuste manual del stock (administración / logística), en unidades
--   p_tipo = 'AJUSTE' (corrección por conteo físico) o 'MERMA' (vencido/malogrado)
-- ---------------------------------------------------------------------
create or replace function fn_ajustar_stock(
  p_producto_colegio_id bigint,
  p_unidades            int,
  p_tipo                tipo_movimiento,
  p_usuario_id          bigint,
  p_observacion         text
) returns void
language plpgsql set search_path = public as $$
declare
  r producto_colegio;
begin
  if p_tipo not in ('AJUSTE', 'MERMA') then raise exception 'Tipo de ajuste inválido'; end if;
  if p_unidades is null or p_unidades < 0 then raise exception 'La cantidad no puede ser negativa'; end if;

  select * into r from producto_colegio where id = p_producto_colegio_id for update;
  if not found then raise exception 'Producto no encontrado'; end if;
  if r.stock_unidades = p_unidades then return; end if;

  update producto_colegio
     set stock_unidades = p_unidades, updated_at = now(), updated_by = p_usuario_id
   where id = r.id;

  insert into movimientos (colegio_id, producto_id, tipo, cantidad, efecto_stock, costo_unitario,
                           monto, stock_resultante, usuario_id, observacion)
  values (r.colegio_id, r.producto_id, p_tipo, abs(p_unidades - r.stock_unidades), p_unidades - r.stock_unidades,
          r.costo_presentacion / r.unidades_por_presentacion,
          round(abs(p_unidades - r.stock_unidades) * r.costo_presentacion / r.unidades_por_presentacion, 2),
          p_unidades, p_usuario_id, p_observacion);
end $$;

-- ---------------------------------------------------------------------
-- El personal guarda lo revisado en el inventario de hoy (si administración lo activó).
--   p_items: [{ "id": producto_colegio_id, "contado": unidades que hay de verdad }]
-- El stock queda en lo contado (movimiento AJUSTE "Ajuste por inventario").
-- Si un producto se revisa otra vez el mismo día, se mantiene lo que decía el sistema la primera vez.
-- ---------------------------------------------------------------------
create or replace function fn_registrar_inventario(
  p_colegio_id bigint,
  p_usuario_id bigint,
  p_items      jsonb
) returns jsonb
language plpgsql set search_path = public as $$
declare
  v_inv     bigint;
  it        jsonb;
  pc        producto_colegio;
  v_contado int;
  v_sistema int;
  v_dif     int := 0;
  v_n       int := 0;
begin
  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'No hay productos para guardar';
  end if;

  -- Solo se puede si administración activó el inventario de hoy para este colegio
  select id into v_inv from inventarios where colegio_id = p_colegio_id and fecha = fn_hoy();
  if not found then raise exception 'El inventario de hoy no está activado. Pídele a administración que lo active.'; end if;
  update inventarios set usuario_id = p_usuario_id, updated_at = now() where id = v_inv;

  for it in select * from jsonb_array_elements(p_items) loop
    v_contado := (it->>'contado')::int;
    if v_contado is null or v_contado < 0 or v_contado > 100000 then raise exception 'Revisa las cantidades'; end if;

    select * into pc from producto_colegio where id = (it->>'id')::bigint and colegio_id = p_colegio_id for update;
    if not found then raise exception 'Hay un producto que no es de tu colegio'; end if;

    select sistema into v_sistema from inventario_items where inventario_id = v_inv and producto_colegio_id = pc.id;
    if not found then v_sistema := pc.stock_unidades; end if;

    insert into inventario_items (inventario_id, producto_colegio_id, producto_id, sistema, contado, costo_unitario, precio, usuario_id)
    values (v_inv, pc.id, pc.producto_id, v_sistema, v_contado,
            case when pc.unidades_por_presentacion > 0 then pc.costo_presentacion / pc.unidades_por_presentacion else 0 end,
            pc.precio_venta, p_usuario_id)
    on conflict (inventario_id, producto_colegio_id) do update
       set contado = excluded.contado, usuario_id = excluded.usuario_id, updated_at = now();

    perform fn_ajustar_stock(pc.id, v_contado, 'AJUSTE', p_usuario_id, 'Ajuste por inventario');
    v_n := v_n + 1;
    if v_contado <> v_sistema then v_dif := v_dif + 1; end if;
  end loop;

  return jsonb_build_object('inventario', v_inv, 'guardados', v_n, 'con_diferencia', v_dif);
end $$;

-- ---------------------------------------------------------------------
-- El personal recibe un envío de cocina: conforme (llegó todo) u
-- observado (llegó menos: se indica cuánto llegó y el motivo).
-- Solo lo recibido entra al stock del colegio.
-- ---------------------------------------------------------------------
create or replace function fn_recibir_envio(
  p_envio_id          bigint,
  p_cantidad_recibida int,
  p_motivo            text,
  p_usuario_id        bigint
) returns jsonb
language plpgsql set search_path = public as $$
declare
  e        envios;
  v_motivo text := nullif(trim(coalesce(p_motivo, '')), '');
  v_estado text;
  v_obs    text;
  v_pre    text;
  v_cajas  int := 0;
  v_upc    int;
  v_sueltas int;
  v_costo  numeric(10,2);
  v_upc_actual int;
begin
  select * into e from envios where id = p_envio_id for update;
  if not found then raise exception 'Envío no encontrado'; end if;
  if e.estado <> 'PENDIENTE' then raise exception 'Este envío ya fue recibido o anulado'; end if;
  -- Puede llegar menos (faltó, se dañó) o MÁS de lo enviado (la cocina anotó menos): se registra lo que llegó
  if p_cantidad_recibida is null or p_cantidad_recibida < 0 or p_cantidad_recibida > 100000 then
    raise exception 'La cantidad recibida no es válida';
  end if;

  v_pre := case when e.origen = 'LOGISTICA' then 'Entrega de logística' else 'Envío de cocina' end;
  if p_cantidad_recibida = e.cantidad_enviada and v_motivo is null then
    v_estado := 'CONFORME';
    v_obs    := v_pre || ': recibido conforme';
  elsif p_cantidad_recibida = e.cantidad_enviada then
    -- Llegó completo pero con observación (ej. "las presas vinieron pequeñas")
    v_estado := 'OBSERVADO';
    v_obs    := v_pre || ': llegaron completas las ' || p_cantidad_recibida || ' (' || v_motivo || ')';
  else
    if v_motivo is null then raise exception 'Indica el motivo de la diferencia'; end if;
    v_estado := 'OBSERVADO';
    v_obs    := v_pre || ': enviaron ' || e.cantidad_enviada || ', llegaron ' || p_cantidad_recibida
                || ' (' || v_motivo || ')';
  end if;
  if e.observacion is not null then v_obs := v_obs || ' · ' || e.observacion; end if;

  update envios
     set cantidad_recibida = p_cantidad_recibida, estado = v_estado, motivo = v_motivo,
         recibido_por = p_usuario_id, recibido_at = now()
   where id = e.id;

  -- Acompañantes (salsas), insumos (hot dog) y fuera de catálogo: se recibe solo para el registro, no entra al stock
  if p_cantidad_recibida > 0 and e.producto_colegio_id is not null
     and not coalesce((select acompanante or envio_insumo from productos where id = e.producto_id), false) then
    if e.origen = 'LOGISTICA' then
      v_costo := e.costo_presentacion;
      if p_cantidad_recibida >= e.cantidad_enviada then
        -- Llegó todo (o de más: lo extra entra como sueltas)
        v_cajas := e.cajas; v_upc := e.unidades_por_caja;
        v_sueltas := e.unidades_sueltas + (p_cantidad_recibida - e.cantidad_enviada);
      else
        -- Llegó menos: cajas completas que alcanzan y el resto sueltas
        v_upc := e.unidades_por_caja;
        if e.cajas > 0 and coalesce(v_upc, 0) > 0 then v_cajas := p_cantidad_recibida / v_upc; end if;
        v_sueltas := p_cantidad_recibida - v_cajas * coalesce(v_upc, 0);
        if v_cajas = 0 then
          -- Sin cajas completas el costo se expresa por la caja que usa hoy el producto
          select unidades_por_presentacion into v_upc_actual from producto_colegio where id = e.producto_colegio_id;
          if v_costo is not null and coalesce(v_upc, 0) > 0 then v_costo := round(v_costo / v_upc * v_upc_actual, 2); end if;
          v_upc := null;
        end if;
      end if;
      perform fn_registrar_ingreso(e.producto_colegio_id, v_cajas, v_upc, v_sueltas, v_costo,
                                   p_usuario_id, null::date, v_obs);
    else
      perform fn_registrar_ingreso(e.producto_colegio_id, 0, null::int, p_cantidad_recibida, null::numeric,
                                   p_usuario_id, null::date, v_obs);
    end if;
  end if;

  return jsonb_build_object('estado', v_estado, 'recibido', p_cantidad_recibida,
                            'faltante', e.cantidad_enviada - p_cantidad_recibida);
end $$;

-- ---------------------------------------------------------------------
-- Cierre del día (el personal confirma que terminó)
-- ---------------------------------------------------------------------
create or replace function fn_cerrar_dia(
  p_colegio_id  bigint,
  p_usuario_id  bigint,
  p_observacion text default null
) returns jsonb
language plpgsql set search_path = public as $$
declare
  v_total numeric(12,2);
  v_unid  int;
begin
  select coalesce(sum(monto), 0), coalesce(sum(cantidad), 0) into v_total, v_unid
    from movimientos
   where colegio_id = p_colegio_id and tipo = 'VENTA' and fecha = fn_hoy();

  insert into cierres_dia (colegio_id, fecha, usuario_id, total_ventas, unidades, observacion)
  values (p_colegio_id, fn_hoy(), p_usuario_id, v_total, v_unid, p_observacion)
  on conflict (colegio_id, fecha) do update
     set total_ventas = excluded.total_ventas, unidades = excluded.unidades,
         usuario_id = excluded.usuario_id,
         observacion = coalesce(excluded.observacion, cierres_dia.observacion),
         created_at = now();

  return jsonb_build_object('total', v_total, 'unidades', v_unid);
end $$;

-- ---------------------------------------------------------------------
-- Caja del día: el personal anota cuánto tiene en físico; se compara con las ventas del sistema
-- ---------------------------------------------------------------------
create or replace function fn_registrar_caja(
  p_colegio_id bigint,
  p_usuario_id bigint,
  p_fisico     numeric,
  p_motivo     text
) returns jsonb
language plpgsql set search_path = public as $$
declare
  v_total  numeric(12,2);
  v_unid   int;
  v_motivo text := nullif(trim(coalesce(p_motivo, '')), '');
begin
  if p_fisico is null or p_fisico < 0 then raise exception 'Escribe cuánto tienes en caja'; end if;

  -- Lo que dice el sistema: las ventas de hoy de ese colegio
  select coalesce(sum(monto), 0), coalesce(sum(cantidad), 0) into v_total, v_unid
    from movimientos
   where colegio_id = p_colegio_id and tipo = 'VENTA' and fecha = fn_hoy();

  if round(p_fisico, 2) <> v_total and v_motivo is null then
    raise exception 'No cuadra: escribe el motivo';
  end if;

  insert into cierres_dia (colegio_id, fecha, usuario_id, total_ventas, unidades, monto_fisico, motivo)
  values (p_colegio_id, fn_hoy(), p_usuario_id, v_total, v_unid, round(p_fisico, 2),
          case when round(p_fisico, 2) <> v_total then v_motivo end)
  on conflict (colegio_id, fecha) do update
     set total_ventas = excluded.total_ventas, unidades = excluded.unidades,
         monto_fisico = excluded.monto_fisico, motivo = excluded.motivo,
         usuario_id = excluded.usuario_id, created_at = now();

  return jsonb_build_object('sistema', v_total, 'fisico', round(p_fisico, 2), 'diferencia', round(p_fisico, 2) - v_total);
end $$;

-- ---------------------------------------------------------------------
-- Copiar el catálogo de un colegio a otro (para abrir un colegio nuevo)
-- ---------------------------------------------------------------------
create or replace function fn_copiar_catalogo(
  p_colegio_origen  bigint,
  p_colegio_destino bigint
) returns int
language plpgsql set search_path = public as $$
declare
  v_n int;
begin
  insert into producto_colegio (colegio_id, producto_id, presentacion, unidades_por_presentacion,
                                costo_presentacion, precio_venta, stock_minimo, activo)
  select p_colegio_destino, producto_id, presentacion, unidades_por_presentacion,
         costo_presentacion, precio_venta, stock_minimo, activo
    from producto_colegio
   where colegio_id = p_colegio_origen
  on conflict (colegio_id, producto_id) do nothing;
  get diagnostics v_n = row_count;
  return v_n;
end $$;

-- ---------------------------------------------------------------------
-- El personal envía su lista
--   p_items: [{ "producto_id": 12 | null, "nombre": "Cucharón", "cantidad": 2, "unidad": "UNIDAD" }]
-- ---------------------------------------------------------------------
create or replace function fn_crear_reposicion(
  p_colegio_id bigint,
  p_usuario_id bigint,
  p_nota       text,
  p_items      jsonb
) returns jsonb
language plpgsql set search_path = public as $$
declare
  r      reposiciones;
  it     jsonb;
  v_ord  int := 0;
  v_prod bigint;
  v_nom  text;
begin
  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'La lista está vacía';
  end if;

  insert into reposiciones (colegio_id, nota, pedido_por)
  values (p_colegio_id, nullif(trim(coalesce(p_nota, '')), ''), p_usuario_id)
  returning * into r;

  for it in select * from jsonb_array_elements(p_items) loop
    v_ord  := v_ord + 1;
    v_prod := nullif(it->>'producto_id', '')::bigint;
    v_nom  := trim(coalesce(it->>'nombre', ''));
    -- Del catálogo: el nombre sale del catálogo
    if v_prod is not null then
      select nombre into v_nom from productos where id = v_prod;
      if not found then raise exception 'Producto no encontrado en el catálogo'; end if;
    end if;
    if v_nom = '' then raise exception 'Falta el nombre de un producto'; end if;
    if coalesce((it->>'cantidad')::int, 0) <= 0 then
      raise exception 'La cantidad de "%" debe ser mayor a 0', v_nom;
    end if;

    insert into reposicion_items (reposicion_id, producto_id, nombre, cantidad, unidad, orden)
    values (r.id, v_prod, v_nom, (it->>'cantidad')::int, upper(coalesce(it->>'unidad', 'UNIDAD')), v_ord);
  end loop;

  return jsonb_build_object('id', r.id, 'codigo', r.codigo);
end $$;

-- ---------------------------------------------------------------------
-- Administración revisa la lista
--   aprobar: p_items trae lo que queda [{ "id": 5, "cantidad": 3 }]; lo que no viene se quita
--   no aprobar: p_aprobar = false y un motivo opcional
-- ---------------------------------------------------------------------
create or replace function fn_revisar_reposicion(
  p_reposicion_id bigint,
  p_usuario_id    bigint,
  p_aprobar       boolean,
  p_items         jsonb,
  p_motivo        text
) returns text
language plpgsql set search_path = public as $$
declare
  r reposiciones;
begin
  select * into r from reposiciones where id = p_reposicion_id for update;
  if not found then raise exception 'Reposición no encontrada'; end if;
  if r.estado <> 'POR_APROBAR' then raise exception 'Esta reposición ya fue revisada o anulada'; end if;

  if not p_aprobar then
    update reposiciones
       set estado = 'RECHAZADA', revisado_por = p_usuario_id, revisado_at = now(),
           motivo_rechazo = nullif(trim(coalesce(p_motivo, '')), '')
     where id = r.id;
    return 'RECHAZADA';
  end if;

  if p_items is null or jsonb_array_length(p_items) = 0 then
    raise exception 'Deja al menos un producto para aprobar (o usa "No aprobar")';
  end if;
  if exists (select 1 from jsonb_array_elements(p_items) x where coalesce((x->>'cantidad')::int, 0) <= 0) then
    raise exception 'Las cantidades aprobadas deben ser mayores a 0';
  end if;

  update reposicion_items i
     set quitado = (x.cantidad is null),
         cantidad_aprobada = case when x.cantidad is not null and x.cantidad <> i.cantidad then x.cantidad end
    from (select ri.id, y.cantidad
            from reposicion_items ri
            left join (select (e->>'id')::bigint as id, (e->>'cantidad')::int as cantidad
                         from jsonb_array_elements(p_items) e) y on y.id = ri.id
           where ri.reposicion_id = r.id) x
   where i.id = x.id;

  if not exists (select 1 from reposicion_items where reposicion_id = r.id and not quitado) then
    raise exception 'Deja al menos un producto para aprobar (o usa "No aprobar")';
  end if;

  update reposiciones
     set estado = 'APROBADA', revisado_por = p_usuario_id, revisado_at = now(), motivo_rechazo = null
   where id = r.id;
  return 'APROBADA';
end $$;

-- ---------------------------------------------------------------------
-- Anota un producto contado en el conteo de hoy (o de esta semana)
-- ---------------------------------------------------------------------
create or replace function fn_anotar_conteo(
  p_producto_colegio_id bigint,
  p_habia               int,
  p_quedan              int,
  p_vendido             int,
  p_ajuste              int,
  p_precio              numeric,
  p_sobrante            int,
  p_motivo              text,
  p_usuario_id          bigint
) returns bigint
language plpgsql set search_path = public as $$
declare
  r       producto_colegio;
  v_tipo  text;
  v_fecha date;
  v_id    bigint;
begin
  select * into r from producto_colegio where id = p_producto_colegio_id;
  if not found then raise exception 'Producto no encontrado'; end if;
  -- Conteo flexible: todo lo que se cuenta queda en el conteo de HOY (del día o de los que se guardan)
  v_tipo  := 'DIA';
  v_fecha := fn_hoy();

  insert into conteos (colegio_id, tipo, fecha, usuario_id)
  values (r.colegio_id, v_tipo, v_fecha, p_usuario_id)
  on conflict (colegio_id, tipo, fecha) do update set usuario_id = excluded.usuario_id, updated_at = now()
  returning id into v_id;

  insert into conteo_items (conteo_id, producto_colegio_id, producto_id, habia, quedan, vendido, ajuste,
                            precio, monto, sobrante, motivo, usuario_id)
  values (v_id, r.id, r.producto_id, p_habia, p_quedan, coalesce(p_vendido, 0), coalesce(p_ajuste, 0),
          coalesce(p_precio, 0), coalesce(p_vendido, 0) * coalesce(p_precio, 0), coalesce(p_sobrante, 0),
          nullif(trim(coalesce(p_motivo, '')), ''), p_usuario_id)
  on conflict (conteo_id, producto_colegio_id) do update
     set quedan     = excluded.quedan,
         vendido    = conteo_items.vendido + excluded.vendido,
         ajuste     = conteo_items.ajuste + excluded.ajuste,
         precio     = excluded.precio,
         monto      = conteo_items.monto + excluded.monto,
         sobrante   = conteo_items.sobrante + excluded.sobrante,
         motivo     = coalesce(excluded.motivo, conteo_items.motivo),
         usuario_id = excluded.usuario_id,
         updated_at = now();
  return v_id;
end $$;

-- ---------------------------------------------------------------------
-- El personal corrige lo que contó HOY de un producto: se deshace y se vuelve a contar
-- (ventas, sobrante, ajuste del conteo y "Preparado en el cafetín" de hoy; lo recibido no se toca)
-- ---------------------------------------------------------------------
create or replace function fn_deshacer_conteo_hoy(
  p_producto_colegio_id bigint,
  p_usuario_id          bigint
) returns jsonb
language plpgsql set search_path = public as $$
declare
  r          producto_colegio;
  v_perec    boolean;
  v_vendido  int;
  v_monto    numeric;
  v_merma    int;
  v_ajuste   int;
  v_prep     int;
  v_desde    timestamptz;
  v_stock    int;
  v_conteo   bigint;
  v_corre    int;
  m          record;
begin
  select * into r from producto_colegio where id = p_producto_colegio_id for update;
  if not found then raise exception 'Producto no encontrado'; end if;
  select perecible into v_perec from productos where id = r.producto_id;

  -- Lo que salió del conteo de hoy
  select coalesce(sum(cantidad) filter (where tipo = 'VENTA'), 0),
         coalesce(sum(monto)    filter (where tipo = 'VENTA'), 0),
         coalesce(sum(cantidad) filter (where tipo = 'MERMA'), 0),
         coalesce(sum(cantidad) filter (where tipo = 'AJUSTE'), 0),
         coalesce(sum(cantidad) filter (where tipo = 'INGRESO'), 0),
         min(created_at)
    into v_vendido, v_monto, v_merma, v_ajuste, v_prep, v_desde
    from movimientos
   where colegio_id = r.colegio_id and producto_id = r.producto_id and fecha = fn_hoy()
     and (tipo in ('VENTA', 'MERMA')
          or (tipo = 'AJUSTE'  and observacion = 'El conteo del personal fue mayor al stock registrado')
          or (tipo = 'INGRESO' and observacion = 'Preparado en el cafetín'));

  if v_desde is null and not (r.ultimo_conteo is not null and (r.ultimo_conteo at time zone 'America/Lima')::date = fn_hoy()) then
    raise exception 'Hoy no se contó este producto';
  end if;

  v_stock := r.stock_unidades + v_vendido + v_merma - v_ajuste - v_prep;
  if v_stock < 0 then
    raise exception 'No se puede deshacer: el stock quedaría negativo. Avisa a administración.';
  end if;

  if v_desde is not null then
    delete from movimientos
     where colegio_id = r.colegio_id and producto_id = r.producto_id and fecha = fn_hoy()
       and (tipo in ('VENTA', 'MERMA')
            or (tipo = 'AJUSTE'  and observacion = 'El conteo del personal fue mayor al stock registrado')
            or (tipo = 'INGRESO' and observacion = 'Preparado en el cafetín'));

    -- Los movimientos que quedan después (ej. un envío recibido más tarde) vuelven a calcular su stock
    select coalesce(sum(efecto_stock), 0) into v_corre
      from movimientos
     where colegio_id = r.colegio_id and producto_id = r.producto_id and created_at < v_desde;
    for m in
      select id, efecto_stock from movimientos
       where colegio_id = r.colegio_id and producto_id = r.producto_id and created_at >= v_desde
       order by created_at, id
    loop
      v_corre := v_corre + m.efecto_stock;
      update movimientos set stock_resultante = v_corre where id = m.id;
    end loop;
  end if;

  -- Vuelve a quedar "por contar"
  update producto_colegio
     set stock_unidades = v_stock, ultimo_conteo = null, updated_at = now(), updated_by = p_usuario_id
   where id = r.id;

  -- Se quita del conteo: el de hoy (se borra la línea); si no está, el semanal de antes (se resta lo de hoy)
  select c.id into v_conteo from conteos c
   where c.colegio_id = r.colegio_id and c.tipo = 'DIA' and c.fecha = fn_hoy()
     and exists (select 1 from conteo_items i where i.conteo_id = c.id and i.producto_colegio_id = r.id);
  if v_conteo is not null then
    v_perec := true;  -- se borra la línea del conteo de hoy
  else
    select id into v_conteo from conteos
     where colegio_id = r.colegio_id and tipo = 'SEMANA' and fecha = date_trunc('week', fn_hoy())::date;
    v_perec := false;
  end if;
  if v_conteo is not null then
    if v_perec then
      delete from conteo_items where conteo_id = v_conteo and producto_colegio_id = r.id;
    else
      update conteo_items
         set vendido = vendido - v_vendido, monto = monto - v_monto, ajuste = ajuste - v_ajuste,
             sobrante = greatest(sobrante - v_merma, 0), quedan = v_stock, updated_at = now()
       where conteo_id = v_conteo and producto_colegio_id = r.id;
      delete from conteo_items
       where conteo_id = v_conteo and producto_colegio_id = r.id
         and vendido <= 0 and ajuste <= 0 and sobrante <= 0;
    end if;
    delete from conteos c where c.id = v_conteo and not exists (select 1 from conteo_items i where i.conteo_id = c.id);
  end if;

  return jsonb_build_object('vendido', v_vendido, 'monto', v_monto, 'sobrante', v_merma, 'stock', v_stock);
end $$;


-- ---------------------------------------------------------------------
-- Logística corrige una entrega (aunque ya la recibieron) y el stock se ajusta
-- ---------------------------------------------------------------------
create or replace function fn_corregir_entrega(
  p_envio_id          bigint,
  p_cajas             int,
  p_unidades_por_caja int,
  p_unidades_sueltas  int,
  p_nota              text,
  p_usuario_id        bigint
) returns jsonb
language plpgsql set search_path = public as $$
declare
  e        envios;
  r        producto_colegio;
  v_nuevo  int;
  v_dif    int := 0;
  v_estado text;
  v_txt    text;
begin
  if p_cajas is null or p_cajas < 0 or p_unidades_sueltas is null or p_unidades_sueltas < 0 then
    raise exception 'Las cantidades no pueden ser negativas';
  end if;
  if p_cajas > 0 and coalesce(p_unidades_por_caja, 0) < 1 then
    raise exception 'Indica cuántas unidades trae cada caja o paquete';
  end if;

  select * into e from envios where id = p_envio_id for update;
  if not found then raise exception 'Entrega no encontrada'; end if;
  if e.origen <> 'LOGISTICA' then raise exception 'Solo se corrigen entregas de logística'; end if;
  if e.estado = 'ANULADO' then raise exception 'La entrega está anulada'; end if;

  v_nuevo := p_cajas * coalesce(p_unidades_por_caja, 0) + p_unidades_sueltas;
  if v_nuevo <= 0 then raise exception 'La cantidad debe ser mayor a 0'; end if;

  v_estado := e.estado;
  if e.estado = 'CONFORME' then
    v_dif := v_nuevo - e.cantidad_recibida;
  elsif e.estado = 'OBSERVADO' then
    if v_nuevo < e.cantidad_recibida then
      raise exception 'Ya llegaron % unidades: la entrega no puede ser menor', e.cantidad_recibida;
    end if;
    if v_nuevo = e.cantidad_recibida then v_estado := 'CONFORME'; end if;
  end if;

  -- Antes de que la reciban es una edición normal (sin nota); después queda anotada, con detalle opcional
  if e.estado <> 'PENDIENTE' then
    v_txt := to_char(now() at time zone 'America/Lima', 'DD/MM HH24:MI') || ': ' || e.cantidad_enviada || ' → ' || v_nuevo
             || coalesce(' (' || nullif(trim(p_nota), '') || ')', '');
  end if;

  update envios
     set cantidad_enviada  = v_nuevo,
         cajas             = p_cajas,
         unidades_por_caja = case when p_cajas > 0 then p_unidades_por_caja else null end,
         unidades_sueltas  = p_unidades_sueltas,
         cantidad_recibida = case when e.estado = 'CONFORME' then v_nuevo else cantidad_recibida end,
         estado            = v_estado,
         motivo            = case when v_estado = 'CONFORME' then null else motivo end,
         correccion        = case when v_txt is null then correccion else coalesce(correccion || ' · ', '') || v_txt end
   where id = e.id;

  -- Ya estaba en el stock: se sube o baja la diferencia (queda en el Historial como ajuste)
  if v_dif <> 0 then
    select * into r from producto_colegio where id = e.producto_colegio_id for update;
    if r.stock_unidades + v_dif < 0 then
      raise exception 'El stock quedaría negativo (hay % y se restarían %). Revísalo con el colegio.', r.stock_unidades, -v_dif;
    end if;
    perform fn_ajustar_stock(r.id, r.stock_unidades + v_dif, 'AJUSTE', p_usuario_id,
      'Corrección de entrega de logística: ' || e.cantidad_enviada || ' → ' || v_nuevo || coalesce(' (' || nullif(trim(p_nota), '') || ')', ''));
  end if;

  return jsonb_build_object('estado', v_estado, 'diferencia', v_dif, 'cantidad', v_nuevo);
end $$;

-- ---------------------------------------------------------------------
-- IA para leer boletas de compra (Entregas → "Llenar con IA")
--   configuracion: claves (cifradas por la app), modelo e instrucciones
--   ia_documentos: memoria de referencia (PDF, fotos) que se pasa en cada lectura
--   ia_equivalencias: cómo sale un producto en la boleta → producto del sistema
-- ---------------------------------------------------------------------
create table configuracion (
  clave       text primary key,
  valor       text not null,
  updated_at  timestamptz not null default now(),
  updated_by  bigint references usuarios(id) on delete set null
);

create table ia_documentos (
  id          bigint generated always as identity primary key,
  nombre      text not null,
  tipo        text not null,
  tamano      int not null,
  datos       text not null,
  created_at  timestamptz not null default now(),
  subido_por  bigint references usuarios(id) on delete set null
);

create table ia_equivalencias (
  id           bigint generated always as identity primary key,
  texto        text not null unique,
  producto_id  bigint not null references productos(id) on delete cascade,
  usos         int not null default 1,
  updated_at   timestamptz not null default now()
);

-- =====================================================================
-- SEGURIDAD
--   La app entra a la base SOLO desde el servidor con la "service_role key".
--   Activamos RLS sin políticas: así nadie puede leer ni escribir con la
--   llave pública (anon) aunque la vea en el navegador.
-- =====================================================================
alter table colegios          enable row level security;
alter table usuarios          enable row level security;
alter table categorias        enable row level security;
alter table productos         enable row level security;
alter table producto_colegio  enable row level security;
alter table movimientos       enable row level security;
alter table historial_precios enable row level security;
alter table cierres_dia       enable row level security;
alter table yape_dia          enable row level security;
alter table inventarios       enable row level security;
alter table inventario_items  enable row level security;
alter table envios            enable row level security;
alter table reposiciones      enable row level security;
alter table reposicion_items  enable row level security;
alter table conteos           enable row level security;
alter table conteo_items      enable row level security;
alter table reportes_mensuales enable row level security;
alter table configuracion     enable row level security;
alter table ia_documentos     enable row level security;
alter table ia_equivalencias  enable row level security;

revoke all on all tables    in schema public from anon, authenticated;
revoke all on all functions in schema public from anon, authenticated, public;
grant  execute on all functions in schema public to service_role;
grant  all on all tables    in schema public to service_role;
grant  all on all sequences in schema public to service_role;

-- Ping diario para que Supabase no pause el proyecto (.github/workflows/keepalive.yml).
-- Solo devuelve 1: es lo único que la llave pública (anon) puede ejecutar.
create or replace function fn_ping()
returns int
language sql
stable
set search_path = public
as $$ select 1 $$;
revoke all on function fn_ping() from public;
grant execute on function fn_ping() to anon;
