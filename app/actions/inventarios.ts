"use server";

import { refresh } from "next/cache";
import { sesionAccion } from "@/lib/auth";
import { check, db, mensajeError } from "@/lib/supabase";
import { fechaCorta, hoyISO } from "@/lib/format";
import type { Resultado } from "@/lib/types";

/** Administración activa el inventario de un colegio para una fecha: solo ese día el personal puede hacerlo */
export async function activarInventario(colegioId: number, fecha: string): Promise<Resultado> {
  try {
    const sesion = await sesionAccion(["ADMIN"]);
    if (!Number.isInteger(colegioId) || colegioId <= 0) return { ok: false, error: "Elige el colegio." };
    if (!/^\d{4}-\d{2}-\d{2}$/.test(fecha)) return { ok: false, error: "Elige la fecha." };
    if (fecha < hoyISO()) return { ok: false, error: "La fecha no puede ser de un día que ya pasó." };
    const ya = check(await db().from("inventarios").select("id").eq("colegio_id", colegioId).eq("fecha", fecha)) as { id: number }[];
    if (ya.length) return { ok: false, error: `Ese colegio ya tiene el inventario activado el ${fechaCorta(fecha)}.` };
    check(await db().from("inventarios").insert({ colegio_id: colegioId, fecha, activado_por: sesion.uid }));
    refresh();
    return { ok: true, mensaje: `Inventario activado para el ${fechaCorta(fecha)}.` };
  } catch (e) {
    return { ok: false, error: mensajeError(e) };
  }
}

/** Quita un inventario activado que todavía no se empezó */
export async function quitarInventario(id: number): Promise<Resultado> {
  try {
    await sesionAccion(["ADMIN"]);
    const items = check(await db().from("inventario_items").select("id").eq("inventario_id", id).limit(1)) as { id: number }[];
    if (items.length) return { ok: false, error: "Ese inventario ya se empezó: no se puede quitar." };
    check(await db().from("inventarios").delete().eq("id", id));
    refresh();
    return { ok: true, mensaje: "Inventario quitado." };
  } catch (e) {
    return { ok: false, error: mensajeError(e) };
  }
}
