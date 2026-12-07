-- =====================================================================
--  LAS FLORES · 40: YAPE QUE RECIBE ADMINISTRACIÓN AL RECOGER
--
--  Betsy recoge el dinero de cada colegio cuando le toca (2 o 3 veces por
--  semana) y ahí también recibe lo cobrado por Yape. En Efectivo anota
--  cuánto Yape recibió y qué días cubre. El sistema suma el efectivo de la
--  caja de esos días + el Yape y lo compara con lo vendido.
--
--  Solo agrega una tabla. No borra datos. Se puede ejecutar más de una vez.
-- =====================================================================

create table if not exists yape_recibido (
  id           bigint generated always as identity primary key,
  colegio_id   bigint not null references colegios(id) on delete cascade,
  -- Días que cubre lo recogido (del último recojo hasta hoy, o lo que diga administración)
  desde        date not null,
  hasta        date not null,
  monto        numeric(12,2) not null check (monto > 0),
  nota         text,
  usuario_id   bigint references usuarios(id) on delete set null,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  constraint yape_recibido_dias check (hasta >= desde)
);
create index if not exists yape_recibido_colegio on yape_recibido (colegio_id, hasta);

alter table yape_recibido enable row level security;
revoke all on yape_recibido from anon, authenticated;
grant all on yape_recibido to service_role;

select 'Listo: Yape recibido' as resultado;
