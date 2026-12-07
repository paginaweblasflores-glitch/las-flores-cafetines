-- =====================================================================
--  LAS FLORES · 41: YAPE DEL DÍA (EN CONTEOS)
--
--  Reemplaza la 40. Betsy anota el Yape de cada día en Conteos (columna
--  "Yape"), aunque lo haga días después. Se suma al efectivo que anotó el
--  personal y sale el total cobrado del día.
--
--  La tabla de la 40 (yape_recibido) queda vacía y sin uso: no se borra
--  aquí para que la página no falle mientras se sube el cambio.
--  No borra datos. Se puede ejecutar más de una vez.
-- =====================================================================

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

alter table yape_dia enable row level security;
revoke all on yape_dia from anon, authenticated;
grant all on yape_dia to service_role;


select 'Listo: Yape del día' as resultado;
