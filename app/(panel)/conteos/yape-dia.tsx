"use client";

import { useState } from "react";
import { Pencil, Plus } from "lucide-react";
import { guardarYapeDia } from "@/app/actions/efectivo";
import { avisar, Modal } from "@/components/ui";
import { fechaLarga, soles } from "@/lib/format";

/** Columna "Yape" de Conteos: "Agregar" o el monto; al tocarlo, una ventana al centro para anotarlo */
export function CeldaYape({ colegioId, colegio, fecha, yape }: { colegioId: number; colegio: string; fecha: string; yape: number | null }) {
  const [abierto, setAbierto] = useState(false);
  const abrir = () => setAbierto(true);
  return (
    // La fila abre el conteo: los clics del Yape (botón y ventana) se quedan aquí
    <span onClick={(e) => e.stopPropagation()}>
      {yape == null ? (
        <button onClick={abrir} className="inline-flex items-center gap-1 rounded-lg border border-dashed border-campo px-2 py-1 text-xs font-medium text-suave hover:border-verde hover:text-verde-700">
          <Plus className="h-3.5 w-3.5" /> Agregar
        </button>
      ) : (
        <button onClick={abrir} className="inline-flex items-center gap-1.5 rounded-lg px-1.5 py-1 font-medium tabular-nums hover:bg-fondo" title="Cambiar el Yape">
          {soles(yape)} <Pencil className="h-3 w-3 text-suave" />
        </button>
      )}
      {abierto && <HojaYape colegioId={colegioId} colegio={colegio} fecha={fecha} yape={yape} cerrar={() => setAbierto(false)} />}
    </span>
  );
}

function HojaYape({ colegioId, colegio, fecha, yape, cerrar }: { colegioId: number; colegio: string; fecha: string; yape: number | null; cerrar: () => void }) {
  const [monto, setMonto] = useState(yape == null ? "" : String(yape));
  const [guardando, setGuardando] = useState(false);
  const n = monto.trim() === "" ? NaN : Number(monto);
  const valido = Number.isFinite(n) && n > 0;

  async function guardar(valor: number | null) {
    if (guardando) return;
    setGuardando(true);
    const r = await guardarYapeDia(colegioId, fecha, valor);
    setGuardando(false);
    if (!r.ok) return avisar(r.error, "error");
    avisar(r.mensaje ?? "Guardado");
    cerrar();
  }

  return (
    <Modal abierto onCerrar={() => !guardando && cerrar()} titulo="Yape del día" subtitulo={`${colegio} · ${fechaLarga(fecha)}`}>
      <div>
        <label className="block">
          <span className="label">¿Cuánto se cobró por Yape ese día? (S/)</span>
          <input
            inputMode="decimal"
            value={monto}
            onChange={(e) => setMonto(e.target.value.replace(",", ".").replace(/[^\d.]/g, ""))}
            onFocus={(e) => e.target.select()}
            onKeyDown={(e) => e.key === "Enter" && valido && guardar(n)}
            placeholder="0.00"
            className="input h-14 text-center text-2xl font-semibold"
            autoFocus
          />
        </label>
        <p className="mt-2 text-xs text-suave">Se suma al efectivo que anotó el personal y sale el total cobrado del día.</p>
        <div className="mt-5 flex flex-wrap justify-end gap-2">
          {yape != null && (
            <button onClick={() => guardar(null)} disabled={guardando} className="btn-secundario mr-auto text-rojo">
              Quitar
            </button>
          )}
          <button onClick={cerrar} disabled={guardando} className="btn-secundario">
            Cancelar
          </button>
          <button onClick={() => guardar(n)} disabled={!valido || guardando} className="btn-primario">
            {guardando ? "Guardando..." : "Guardar"}
          </button>
        </div>
      </div>
    </Modal>
  );
}
