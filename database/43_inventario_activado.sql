-- =====================================================================
--  LAS FLORES · 43: EL INVENTARIO LO ACTIVA ADMINISTRACIÓN
--
--  Betsy activa el inventario de un colegio para una fecha. Solo ese día
--  el personal puede revisar su almacén; los demás días no se puede.
--
--  No borra datos. Se puede ejecutar más de una vez.
-- =====================================================================

alter table inventarios add column if not exists activado_por bigint references usuarios(id) on delete set null;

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

revoke all on function fn_registrar_inventario(bigint, bigint, jsonb) from public, anon, authenticated;
grant execute on function fn_registrar_inventario(bigint, bigint, jsonb) to service_role;

select 'Listo: el inventario lo activa administración' as resultado;
