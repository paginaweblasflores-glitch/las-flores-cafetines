"use server";

import { refresh } from "next/cache";
import { sesionAccion } from "@/lib/auth";
import { check, db, mensajeError } from "@/lib/supabase";
import { hoyISO } from "@/lib/format";
import type { Resultado } from "@/lib/types";

/**
 * Administración anota el Yape de un día de un colegio (puede ser días después).
 * Sin monto (o en 0) se quita el de ese día.
 */
export async function guardarYapeDia(colegioId: number, fecha: string, monto: number | null): Promise<Resultado> {
  try {
    const sesion = await sesionAccion(["ADMIN"]);
    if (!Number.isInteger(colegioId) || colegioId <= 0) return { ok: false, error: "Colegio no válido." };
    if (!/^\d{4}-\d{2}-\d{2}$/.test(fecha) || fecha > hoyISO()) return { ok: false, error: "Fecha no válida." };
    if (monto === null || monto === 0) {
      check(await db().from("yape_dia").delete().eq("colegio_id", colegioId).eq("fecha", fecha));
      refresh();
      return { ok: true, mensaje: "Yape quitado." };
    }
    if (!Number.isFinite(monto) || monto < 0 || monto > 100000) return { ok: false, error: "Escribe un monto válido." };
    check(
      await db()
        .from("yape_dia")
        .upsert(
          { colegio_id: colegioId, fecha, monto: Math.round(monto * 100) / 100, usuario_id: sesion.uid, updated_at: new Date().toISOString() },
          { onConflict: "colegio_id,fecha" },
        ),
    );
    refresh();
    return { ok: true, mensaje: "Yape guardado." };
  } catch (e) {
    return { ok: false, error: mensajeError(e) };
  }
}
