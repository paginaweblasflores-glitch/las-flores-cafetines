"use client";

import { useState } from "react";
import { Pencil, Plus, Smartphone, Trash2 } from "lucide-react";
import { borrarYape, guardarYape } from "@/app/actions/efectivo";
import { avisar, Modal } from "@/components/ui";
import { fechaCorta, soles } from "@/lib/format";

export type YapeAnotado = { id: number; colegioId: number; desde: string; hasta: string; monto: number; nota: string | null };
type Colegio = { id: number; nombre: string };

const diaSiguiente = (iso: string) => {
  const d = new Date(`${iso}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + 1);
  return d.toISOString().slice(0, 10);
};

/** "Anotar Yape": abre la hoja con los días desde el último recojo de ese colegio hasta hoy */
export function BotonYape({ colegios, ultimoRecojo, hoy, lunes }: { colegios: Colegio[]; ultimoRecojo: Record<number, string | null>; hoy: string; lunes: string }) {
  const [abierto, setAbierto] = useState(false);
  return (
    <>
      <button onClick={() => setAbierto(true)} className="btn-primario">
        <Plus className="h-4 w-4" /> Anotar Yape
      </button>
      {abierto && <HojaYape colegios={colegios} ultimoRecojo={ultimoRecojo} hoy={hoy} lunes={lunes} cerrar={() => setAbierto(false)} />}
    </>
  );
}

/** Corregir o quitar un Yape ya anotado */
export function AccionesYape({ yape, colegios, hoy }: { yape: YapeAnotado; colegios: Colegio[]; hoy: string }) {
  const [editando, setEditando] = useState(false);
  const [borrando, setBorrando] = useState(false);
  const [ocupado, setOcupado] = useState(false);

  async function borrar() {
    setOcupado(true);
    const r = await borrarYape(yape.id);
    setOcupado(false);
    if (!r.ok) return avisar(r.error, "error");
    avisar(r.mensaje ?? "Quitado");
    setBorrando(false);
  }

  return (
    <span className="flex justify-end gap-1">
      <button onClick={() => setEditando(true)} className="rounded-lg p-1.5 text-suave hover:bg-fondo hover:text-tinta" title="Corregir" aria-label="Corregir Yape">
        <Pencil className="h-4 w-4" />
      </button>
      <button onClick={() => setBorrando(true)} className="rounded-lg p-1.5 text-suave hover:bg-rojo-50 hover:text-rojo" title="Quitar" aria-label="Quitar Yape">
        <Trash2 className="h-4 w-4" />
      </button>
      {editando && <HojaYape colegios={colegios} ultimoRecojo={{}} hoy={hoy} lunes={yape.desde} yape={yape} cerrar={() => setEditando(false)} />}
      <Modal
        abierto={borrando}
        onCerrar={() => !ocupado && setBorrando(false)}
        titulo="¿Quitar este Yape?"
        subtitulo={`${soles(yape.monto)} · del ${fechaCorta(yape.desde)} al ${fechaCorta(yape.hasta)}`}
      >
        <div className="flex justify-end gap-2">
          <button onClick={() => setBorrando(false)} disabled={ocupado} className="btn-secundario">
            Cancelar
          </button>
          <button onClick={borrar} disabled={ocupado} className="btn-peligro">
            {ocupado ? "Quitando..." : "Sí, quitar"}
          </button>
        </div>
      </Modal>
    </span>
  );
}

function HojaYape({
  colegios,
  ultimoRecojo,
  hoy,
  lunes,
  yape,
  cerrar,
}: {
  colegios: Colegio[];
  ultimoRecojo: Record<number, string | null>;
  hoy: string;
  lunes: string;
  yape?: YapeAnotado;
  cerrar: () => void;
}) {
  // Por defecto: desde el día siguiente al último recojo de ese colegio (o el lunes) hasta hoy
  const desdeDe = (cid: number) => {
    const u = ultimoRecojo[cid];
    return u && u < hoy ? diaSiguiente(u) : lunes;
  };
  const inicial = yape?.colegioId ?? colegios[0]?.id ?? 0;
  const [colegioId, setColegioId] = useState(inicial);
  const [desde, setDesde] = useState(yape?.desde ?? desdeDe(inicial));
  const [hasta, setHasta] = useState(yape?.hasta ?? hoy);
  const [monto, setMonto] = useState(yape ? String(yape.monto) : "");
  const [nota, setNota] = useState(yape?.nota ?? "");
  const [guardando, setGuardando] = useState(false);
  const n = monto.trim() === "" ? NaN : Number(monto);
  const listo = colegioId > 0 && !!desde && !!hasta && desde <= hasta && Number.isFinite(n) && n > 0;

  async function guardar() {
    if (!listo || guardando) return;
    setGuardando(true);
    const r = await guardarYape({ id: yape?.id, colegioId, desde, hasta, monto: n, nota });
    setGuardando(false);
    if (!r.ok) return avisar(r.error, "error");
    avisar(r.mensaje ?? "Guardado");
    cerrar();
  }

  return (
    <Modal abierto onCerrar={() => !guardando && cerrar()} titulo={yape ? "Corregir Yape" : "Anotar Yape recibido"} subtitulo="Lo que te entregaron por Yape al recoger el dinero.">
      <div className="grid gap-3">
        <div>
          <p className="label">Colegio</p>
          <div className="flex flex-wrap gap-2">
            {colegios.map((c) => (
              <button
                key={c.id}
                type="button"
                disabled={!!yape}
                onClick={() => {
                  setColegioId(c.id);
                  setDesde(desdeDe(c.id));
                }}
                className={`rounded-xl px-3.5 py-2 text-sm font-medium ${
                  colegioId === c.id ? "bg-panel text-white" : "border border-borde bg-white text-suave"
                } disabled:opacity-60`}
              >
                {c.nombre}
              </button>
            ))}
          </div>
        </div>
        <div className="grid grid-cols-2 gap-3">
          <label className="block">
            <span className="label">Días que cubre: del</span>
            <input type="date" value={desde} max={hasta} onChange={(e) => setDesde(e.target.value)} className="input" />
          </label>
          <label className="block">
            <span className="label">al</span>
            <input type="date" value={hasta} max={hoy} onChange={(e) => setHasta(e.target.value)} className="input" />
          </label>
        </div>
        <label className="block">
          <span className="label">Monto de Yape (S/)</span>
          <input
            inputMode="decimal"
            value={monto}
            onChange={(e) => setMonto(e.target.value.replace(",", ".").replace(/[^\d.]/g, ""))}
            onFocus={(e) => e.target.select()}
            placeholder="0.00"
            className="input h-12 text-center text-xl font-semibold"
            autoFocus
          />
        </label>
        <label className="block">
          <span className="label">Nota (opcional)</span>
          <input value={nota} onChange={(e) => setNota(e.target.value)} className="input" placeholder="Ej: incluye un Yape del viernes" />
        </label>
        <p className="flex items-start gap-2 rounded-xl bg-fondo px-3 py-2 text-xs text-suave">
          <Smartphone className="mt-0.5 h-3.5 w-3.5 shrink-0" />
          Se suma al efectivo que el personal anotó esos días y se compara con lo vendido.
        </p>
      </div>
      <div className="mt-5 grid grid-cols-2 gap-2">
        <button onClick={cerrar} disabled={guardando} className="btn-secundario h-11">
          Cancelar
        </button>
        <button onClick={guardar} disabled={!listo || guardando} className="btn-primario h-11">
          {guardando ? "Guardando..." : "Guardar"}
        </button>
      </div>
    </Modal>
  );
}
