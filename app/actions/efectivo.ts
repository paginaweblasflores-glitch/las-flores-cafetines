"use server";

import { refresh } from "next/cache";
import { sesionAccion } from "@/lib/auth";
import { check, db, mensajeError } from "@/lib/supabase";
import { fechaCorta, hoyISO } from "@/lib/format";
import type { Resultado } from "@/lib/types";

const esFecha = (v: string) => /^\d{4}-\d{2}-\d{2}$/.test(v);

/**
 * Administración anota el Yape que recibió al recoger el dinero de un colegio y qué días cubre.
 * Con id, corrige uno ya anotado.
 */
export async function guardarYape(d: { id?: number; colegioId: number; desde: string; hasta: string; monto: number; nota: string }): Promise<Resultado> {
  try {
    const sesion = await sesionAccion(["ADMIN"]);
    if (!Number.isInteger(d.colegioId) || d.colegioId <= 0) return { ok: false, error: "Elige el colegio." };
    if (!esFecha(d.desde) || !esFecha(d.hasta)) return { ok: false, error: "Revisa las fechas." };
    if (d.desde > d.hasta) return { ok: false, error: "La fecha «del» no puede ser después de «al»." };
    if (d.hasta > hoyISO()) return { ok: false, error: "No puede cubrir días que todavía no pasan." };
    if (!Number.isFinite(d.monto) || d.monto <= 0 || d.monto > 100000) return { ok: false, error: "Escribe el monto de Yape (mayor a 0)." };

    // Los días de un recojo no se cruzan con los de otro del mismo colegio (si no, el Yape se contaría dos veces)
    let q = db()
      .from("yape_recibido")
      .select("id, desde, hasta")
      .eq("colegio_id", d.colegioId)
      .lte("desde", d.hasta)
      .gte("hasta", d.desde);
    if (d.id) q = q.neq("id", d.id);
    const cruce = check(await q.limit(1)) as { id: number; desde: string; hasta: string }[];
    if (cruce.length) {
      const c = cruce[0];
      return { ok: false, error: `Esos días ya están en otro Yape (del ${fechaCorta(c.desde)} al ${fechaCorta(c.hasta)}). Cambia las fechas.` };
    }

    const fila = {
      colegio_id: d.colegioId,
      desde: d.desde,
      hasta: d.hasta,
      monto: Math.round(d.monto * 100) / 100,
      nota: d.nota.trim() || null,
      usuario_id: sesion.uid,
      updated_at: new Date().toISOString(),
    };
    if (d.id) {
      const res = check(await db().from("yape_recibido").update(fila).eq("id", d.id).select("id")) as { id: number }[];
      if (res.length === 0) return { ok: false, error: "Ese Yape ya no existe. Recarga la página." };
    } else {
      check(await db().from("yape_recibido").insert(fila));
    }
    refresh();
    return { ok: true, mensaje: d.id ? "Yape corregido." : "Yape anotado." };
  } catch (e) {
    return { ok: false, error: mensajeError(e) };
  }
}

/** Quita un Yape anotado por error */
export async function borrarYape(id: number): Promise<Resultado> {
  try {
    await sesionAccion(["ADMIN"]);
    check(await db().from("yape_recibido").delete().eq("id", id));
    refresh();
    return { ok: true, mensaje: "Yape quitado." };
  } catch (e) {
    return { ok: false, error: mensajeError(e) };
  }
}
