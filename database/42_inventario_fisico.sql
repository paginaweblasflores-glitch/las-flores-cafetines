-- =====================================================================
--  LAS FLORES · 42: INVENTARIO FÍSICO
--
--  El personal revisa lo que hay de verdad en su almacén (lo que manda
--  logística): marca que coincide o escribe cuánto hay. Al guardar, el
--  stock queda en lo contado ("Ajuste por inventario") y administración
--  ve el resultado: qué coincidió, qué faltó o sobró y cuánto vale.
--
--  Solo agrega tablas y una función. No borra datos.
--  Se puede ejecutar más de una vez.
-- =====================================================================

-- Inventario físico: el personal revisa lo que hay de verdad en su almacén (uno por colegio y día)
create table if not exists inventarios (
  id          bigint generated always as identity primary key,
  colegio_id  bigint not null references colegios(id) on delete cascade,
  fecha       date not null default fn_hoy(),
  usuario_id  bigint references usuarios(id) on delete set null,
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

-- ---------------------------------------------------------------------
-- El personal guarda lo revisado en el inventario de hoy.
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

  insert into inventarios (colegio_id, fecha, usuario_id)
  values (p_colegio_id, fn_hoy(), p_usuario_id)
  on conflict (colegio_id, fecha) do update set updated_at = now(), usuario_id = excluded.usuario_id
  returning id into v_inv;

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

alter table inventarios      enable row level security;
alter table inventario_items enable row level security;
revoke all on inventarios, inventario_items from anon, authenticated;
grant all on inventarios, inventario_items to service_role;
revoke all on function fn_registrar_inventario(bigint, bigint, jsonb) from public, anon, authenticated;
grant execute on function fn_registrar_inventario(bigint, bigint, jsonb) to service_role;

select 'Listo: inventario físico' as resultado;
