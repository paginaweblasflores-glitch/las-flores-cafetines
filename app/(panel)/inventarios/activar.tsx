"use client";

import { useState } from "react";
import { CalendarPlus, Trash2 } from "lucide-react";
import { activarInventario, quitarInventario } from "@/app/actions/inventarios";
import { avisar, Modal } from "@/components/ui";
import { fechaLarga } from "@/lib/format";

/** "Activar inventario": colegio y fecha. Solo ese día el personal puede revisar su almacén */
export function BotonActivar({ colegios, colegioInicial, hoy }: { colegios: { id: number; nombre: string }[]; colegioInicial: number; hoy: string }) {
  const [abierto, setAbierto] = useState(false);
  const [colegioId, setColegioId] = useState(colegioInicial);
  const [fecha, setFecha] = useState(hoy);
  const [guardando, setGuardando] = useState(false);

  async function guardar() {
    if (guardando || !fecha) return;
    setGuardando(true);
    const r = await activarInventario(colegioId, fecha);
    setGuardando(false);
    if (!r.ok) return avisar(r.error, "error");
    avisar(r.mensaje ?? "Activado");
    setAbierto(false);
  }

  return (
    <>
      <button onClick={() => setAbierto(true)} className="btn-primario">
        <CalendarPlus className="h-4 w-4" /> Activar inventario
      </button>
      <Modal abierto={abierto} onCerrar={() => !guardando && setAbierto(false)} titulo="Activar inventario" subtitulo="Solo ese día el personal podrá revisar su almacén.">
        <div className="grid gap-3">
          <div>
            <p className="label">Colegio</p>
            <div className="flex flex-wrap gap-2">
              {colegios.map((c) => (
                <button
                  key={c.id}
                  type="button"
                  onClick={() => setColegioId(c.id)}
                  className={`rounded-xl px-3.5 py-2 text-sm font-medium ${colegioId === c.id ? "bg-panel text-white" : "border border-borde bg-white text-suave"}`}
                >
                  {c.nombre}
                </button>
              ))}
            </div>
          </div>
          <label className="block">
            <span className="label">Fecha</span>
            <input type="date" value={fecha} min={hoy} onChange={(e) => setFecha(e.target.value)} className="input" />
            {fecha && <span className="mt-1 block text-xs text-suave first-letter:uppercase">{fechaLarga(fecha)}</span>}
          </label>
        </div>
        <div className="mt-5 grid grid-cols-2 gap-2">
          <button onClick={() => setAbierto(false)} disabled={guardando} className="btn-secundario h-11">
            Cancelar
          </button>
          <button onClick={guardar} disabled={guardando || !fecha} className="btn-primario h-11">
            {guardando ? "Guardando..." : "Activar"}
          </button>
        </div>
      </Modal>
    </>
  );
}

/** Quitar un inventario activado que aún no se empezó */
export function BotonQuitar({ id, fecha }: { id: number; fecha: string }) {
  const [abierto, setAbierto] = useState(false);
  const [ocupado, setOcupado] = useState(false);

  async function quitar() {
    setOcupado(true);
    const r = await quitarInventario(id);
    setOcupado(false);
    if (!r.ok) return avisar(r.error, "error");
    avisar(r.mensaje ?? "Quitado");
    setAbierto(false);
  }

  return (
    <>
      <button onClick={() => setAbierto(true)} className="rounded-lg p-1.5 text-suave hover:bg-rojo-50 hover:text-rojo" title="Quitar" aria-label="Quitar inventario">
        <Trash2 className="h-4 w-4" />
      </button>
      <Modal abierto={abierto} onCerrar={() => !ocupado && setAbierto(false)} titulo="¿Quitar este inventario?" subtitulo={fechaLarga(fecha)}>
        <div className="flex justify-end gap-2">
          <button onClick={() => setAbierto(false)} disabled={ocupado} className="btn-secundario">
            Cancelar
          </button>
          <button onClick={quitar} disabled={ocupado} className="btn-peligro">
            {ocupado ? "Quitando..." : "Sí, quitar"}
          </button>
        </div>
      </Modal>
    </>
  );
}
