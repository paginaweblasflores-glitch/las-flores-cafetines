"use client";

import { useState } from "react";
import { Check, CheckCircle2, ChevronDown, PackagePlus, Save, Search, TriangleAlert, X } from "lucide-react";
import { crearProductoArranque, registrarInventario } from "@/app/actions/personal";
import { avisar, Inicial, Modal } from "@/components/ui";
import { bajoDeBarra, useTecladoAbierto } from "@/components/navegacion-inferior";
import { buscarPorNombre, fechaISOLima, litrosTexto, mayusculas, numero, partesPorEnvase, stockEnCompra } from "@/lib/format";
import type { ProductoConteo } from "./conteo";

/** Lo que ya se revisó hoy: lo que decía el sistema y lo que había */
export type RevisadoHoy = { sistema: number; contado: number };

/** Cómo se escribe la cantidad de un producto: en litros, en paquetes + sueltas o en unidades */
function formaDe(p: ProductoConteo) {
  const enLitros = p.presentacion === "LITRO" && p.unidadesPorPresentacion > 0;
  const porLitro = enLitros ? partesPorEnvase("LITRO", p.unidadesPorPresentacion) : 1;
  const compra = stockEnCompra(p.presentacion, p.unidadesPorPresentacion);
  return { enLitros, porLitro, compra, enPaquetes: !enLitros && compra.factor > 1 };
}

/** "2 paquetes + 3 sueltas (27 unid.)", "4.5 L" o "12 unid." */
function cantidadTexto(p: ProductoConteo, unidades: number) {
  const f = formaDe(p);
  if (f.enLitros) return `${litrosTexto(unidades / f.porLitro)} L`;
  if (!f.enPaquetes) return `${numero(unidades)} unid.`;
  const pq = Math.floor(unidades / f.compra.factor);
  const su = unidades - pq * f.compra.factor;
  const partes = [pq ? `${pq} ${pq === 1 ? f.compra.singular : f.compra.plural}` : "", su ? `${su} suelta${su === 1 ? "" : "s"}` : ""].filter(Boolean);
  return `${partes.join(" + ") || "0"} (${numero(unidades)} unid.)`;
}

/** "Coincide", "Faltan 2 unid." o "Sobran 1 unid." */
function Resultado({ sistema, contado }: { sistema: number; contado: number }) {
  if (contado === sistema) return <span className="chip chip-exito">Coincide</span>;
  return (
    <span className="chip chip-atencion">
      {contado < sistema ? "Faltan" : "Sobran"} {numero(Math.abs(contado - sistema))} unid.
    </span>
  );
}

/**
 * Inventario: el personal revisa lo que hay de verdad en su almacén (lo que manda logística).
 * ✓ si coincide con el sistema; ✗ y escribe cuánto hay. Al guardar, su stock queda con lo contado.
 */
export function InventarioFisico({
  productos,
  revisadosHoy,
  categorias,
  hoy,
}: {
  productos: ProductoConteo[];
  revisadosHoy: Record<number, RevisadoHoy>;
  categorias: { id: number; nombre: string }[];
  hoy: string;
}) {
  const teclado = useTecladoAbierto();
  const [busqueda, setBusqueda] = useState("");
  // Lo marcado y aún no guardado: producto → unidades que hay
  const [marcas, setMarcas] = useState<Record<number, number>>({});
  const [escribiendo, setEscribiendo] = useState<ProductoConteo | null>(null);
  const [guardando, setGuardando] = useState(false);
  const [creando, setCreando] = useState(false);
  const [verRevisados, setVerRevisados] = useState(false);

  const pendientes = productos.filter((p) => !revisadosHoy[p.id]);
  const revisados = productos.filter((p) => revisadosHoy[p.id]);
  const lista = buscarPorNombre(pendientes, busqueda, (p) => p.nombre);
  const marcados = Object.keys(marcas).length;
  // Lo vendido sale de los conteos: si no se contó hoy, la venta saldría como faltante
  const sinContarHoy = pendientes.filter((p) => p.stock > 0 && (!p.ultimoConteo || fechaISOLima(p.ultimoConteo) !== hoy)).length;

  async function guardar() {
    if (!marcados || guardando) return;
    setGuardando(true);
    const r = await registrarInventario(Object.entries(marcas).map(([id, contado]) => ({ id: Number(id), contado })));
    setGuardando(false);
    if (!r.ok) return avisar(r.error, "error");
    avisar(
      `${r.guardados} producto${r.guardados === 1 ? "" : "s"} revisado${r.guardados === 1 ? "" : "s"}` +
        (r.conDiferencia ? ` · ${r.conDiferencia} con diferencia: tu stock ya quedó corregido` : " · todo coincide"),
    );
    setMarcas({});
  }

  const marcar = (id: number, contado: number) => setMarcas((m) => ({ ...m, [id]: contado }));
  const desmarcar = (id: number) =>
    setMarcas((m) => {
      const n = { ...m };
      delete n[id];
      return n;
    });

  return (
    <div className="pt-1" style={{ paddingBottom: marcados ? "6rem" : undefined }}>
      <div className="rounded-2xl bg-verde-50 px-4 py-3 text-sm text-verde-700">
        <p className="font-semibold">
          {pendientes.length ? `Revisaste ${revisados.length} de ${productos.length} hoy` : "¡Revisaste todo tu almacén hoy!"}
        </p>
        <p className="mt-0.5 text-xs">
          Mira cuánto hay de verdad. Si es lo que dice el sistema, toca <b>✓</b>; si no, toca <b>✗</b> y escribe cuánto hay. Al guardar, tu stock queda con lo
          que contaste.
        </p>
      </div>

      {sinContarHoy > 0 && (
        <p className="mt-3 flex items-start gap-2 rounded-xl bg-ambar-50 px-3 py-2 text-xs text-[#8a5a00]">
          <TriangleAlert className="mt-0.5 h-3.5 w-3.5 shrink-0" />
          <span>
            {sinContarHoy} producto{sinContarHoy === 1 ? "" : "s"} no se contaron hoy. Cuéntalos primero en «Contar los demás»: si no, lo que se vendió
            saldría como faltante.
          </span>
        </p>
      )}

      <button
        type="button"
        onClick={() => setCreando(true)}
        className="mt-3 flex w-full items-center justify-center gap-2 rounded-xl border border-dashed border-campo bg-white px-4 py-3 text-sm font-medium text-tinta active:bg-fondo"
      >
        <PackagePlus className="h-4 w-4" /> Tengo un producto que no está en la lista
      </button>

      {pendientes.length > 0 && (
        <div className="relative mt-3">
          <Search className="pointer-events-none absolute top-1/2 left-3.5 h-4 w-4 -translate-y-1/2 text-suave" />
          <input value={busqueda} onChange={(e) => setBusqueda(e.target.value)} placeholder="Buscar producto..." className="input py-3 pl-10 text-base" />
        </div>
      )}

      {pendientes.length === 0 ? (
        <div className="card mt-3 flex flex-col items-center px-6 py-10 text-center">
          <CheckCircle2 className="mb-2 h-10 w-10 text-verde-700" />
          <p className="font-medium">Revisaste los {productos.length} productos</p>
          <p className="mt-1 text-sm text-suave">Tu stock ya está igual a lo que hay en tu almacén.</p>
        </div>
      ) : (
        <ul className="card mt-3 divide-y divide-borde overflow-hidden">
          {lista.map((p) => {
            const marca = marcas[p.id];
            return (
              <li key={p.id} className={`flex items-center gap-3 px-3.5 py-2.5 ${marca != null ? "bg-verde-50/60" : ""}`}>
                <Inicial nombre={p.nombre} />
                <div className="min-w-0 flex-1">
                  <p className="truncate font-medium">{p.nombre}</p>
                  <p className="text-xs text-suave">Sistema: {cantidadTexto(p, p.stock)}</p>
                  {marca != null && (
                    <p className="mt-1 flex flex-wrap items-center gap-1.5 text-xs">
                      <Resultado sistema={p.stock} contado={marca} />
                      {marca !== p.stock && <span className="text-suave">hay {cantidadTexto(p, marca)}</span>}
                      <button onClick={() => desmarcar(p.id)} className="font-medium text-suave underline">
                        deshacer
                      </button>
                    </p>
                  )}
                </div>
                {marca == null && (
                  <div className="flex shrink-0 gap-1.5">
                    <button
                      onClick={() => marcar(p.id, p.stock)}
                      className="grid h-11 w-11 place-items-center rounded-xl border border-verde/50 bg-white text-verde-700 active:bg-verde-50"
                      aria-label={`${p.nombre}: coincide`}
                      title="Coincide"
                    >
                      <Check className="h-5 w-5" />
                    </button>
                    <button
                      onClick={() => setEscribiendo(p)}
                      className="grid h-11 w-11 place-items-center rounded-xl border border-rojo/40 bg-white text-rojo active:bg-rojo-50"
                      aria-label={`${p.nombre}: no coincide`}
                      title="No coincide"
                    >
                      <X className="h-5 w-5" />
                    </button>
                  </div>
                )}
              </li>
            );
          })}
          {lista.length === 0 && <li className="px-4 py-8 text-center text-sm text-suave">No hay productos con &quot;{busqueda}&quot;.</li>}
        </ul>
      )}

      {/* Lo ya revisado hoy (se puede volver a revisar) */}
      {revisados.length > 0 && (
        <div className="mt-4">
          <button onClick={() => setVerRevisados((v) => !v)} className="flex w-full items-center justify-between px-1 py-2 text-sm font-medium text-suave">
            Ya revisados hoy ({revisados.length})
            <ChevronDown className={`h-4 w-4 transition-transform ${verRevisados ? "rotate-180" : ""}`} />
          </button>
          {verRevisados && (
            <ul className="card divide-y divide-borde overflow-hidden">
              {revisados.map((p) => {
                const r = revisadosHoy[p.id];
                return (
                  <li key={p.id} className="flex items-center gap-3 px-3.5 py-2.5">
                    <Inicial nombre={p.nombre} />
                    <div className="min-w-0 flex-1">
                      <p className="truncate font-medium">{p.nombre}</p>
                      <p className="mt-0.5 flex flex-wrap items-center gap-1.5 text-xs text-suave">
                        <Resultado sistema={r.sistema} contado={marcas[p.id] ?? r.contado} /> hay {cantidadTexto(p, marcas[p.id] ?? r.contado)}
                        {marcas[p.id] != null && <b className="text-verde-700">· por guardar</b>}
                      </p>
                    </div>
                    <button onClick={() => setEscribiendo(p)} className="shrink-0 rounded-lg border border-borde px-2.5 py-1.5 text-xs font-medium">
                      Revisar otra vez
                    </button>
                  </li>
                );
              })}
            </ul>
          )}
        </div>
      )}

      {marcados > 0 && (
        <div className="fixed inset-x-0 z-20 border-t border-borde bg-white/95 backdrop-blur" style={{ bottom: bajoDeBarra(teclado) }}>
          <div className="mx-auto max-w-3xl px-4 py-3">
            <button onClick={guardar} disabled={guardando} className="btn-primario h-12 w-full text-base">
              <Save className="h-4 w-4" />
              {guardando ? "Guardando..." : `Guardar ${marcados} producto${marcados === 1 ? "" : "s"}`}
            </button>
          </div>
        </div>
      )}

      {escribiendo && (
        <HojaCuantosHay
          key={escribiendo.id}
          p={escribiendo}
          sistema={revisadosHoy[escribiendo.id]?.sistema ?? escribiendo.stock}
          cerrar={() => setEscribiendo(null)}
          listo={(contado) => {
            marcar(escribiendo.id, contado);
            setEscribiendo(null);
          }}
        />
      )}
      {creando && <HojaProductoNuevo categorias={categorias} cerrar={() => setCreando(false)} />}
    </div>
  );
}

/** ✗: cuántos hay de verdad (en litros, paquetes + sueltas o unidades) y si faltan o sobran */
function HojaCuantosHay({ p, sistema, cerrar, listo }: { p: ProductoConteo; sistema: number; cerrar: () => void; listo: (contado: number) => void }) {
  const f = formaDe(p);
  const [litros, setLitros] = useState("");
  const [paquetes, setPaquetes] = useState("");
  const [sueltas, setSueltas] = useState("");
  const digitos = (v: string) => v.replace(/\D/g, "");
  const vacio = f.enLitros ? litros === "" : paquetes === "" && sueltas === "";
  const contado = f.enLitros ? Math.round(Number(litros || 0) * f.porLitro) : Number(paquetes || 0) * (f.enPaquetes ? f.compra.factor : 1) + Number(sueltas || 0);
  const campo = "input h-14 text-center text-2xl font-semibold";

  return (
    <Modal abierto onCerrar={cerrar} titulo={p.nombre} subtitulo={`El sistema dice ${cantidadTexto(p, sistema)}`}>
      <p className="label">¿Cuánto hay de verdad?</p>
      {f.enLitros ? (
        <div className="flex items-center gap-2">
          <input
            inputMode="decimal"
            value={litros}
            onChange={(e) => {
              const limpio = e.target.value.replace(",", ".").replace(/[^\d.]/g, "");
              const [ent, ...dec] = limpio.split(".");
              setLitros(dec.length ? `${ent}.${dec.join("").slice(0, 2)}` : ent);
            }}
            placeholder="0"
            className={campo}
            autoFocus
          />
          <span className="text-suave">litros</span>
        </div>
      ) : f.enPaquetes ? (
        <div className="grid grid-cols-2 gap-3">
          <label className="block">
            <span className="mb-1 block text-xs text-suave capitalize">{f.compra.plural}</span>
            <input inputMode="numeric" value={paquetes} onChange={(e) => setPaquetes(digitos(e.target.value))} placeholder="0" className={campo} autoFocus />
          </label>
          <label className="block">
            <span className="mb-1 block text-xs text-suave">Sueltas</span>
            <input inputMode="numeric" value={sueltas} onChange={(e) => setSueltas(digitos(e.target.value))} placeholder="0" className={campo} />
          </label>
        </div>
      ) : (
        <input inputMode="numeric" value={sueltas} onChange={(e) => setSueltas(digitos(e.target.value))} placeholder="0" className={campo} autoFocus />
      )}

      {!vacio && (
        <p className={`mt-3 rounded-xl px-3 py-2 text-sm ${contado === sistema ? "bg-verde-50 text-verde-700" : "bg-ambar-50 text-[#8a5a00]"}`}>
          Hay <b>{cantidadTexto(p, contado)}</b>.{" "}
          {contado === sistema ? "Coincide con el sistema." : `${contado < sistema ? "Faltan" : "Sobran"} ${numero(Math.abs(contado - sistema))} unid.`}
        </p>
      )}

      <div className="mt-5 grid grid-cols-2 gap-2">
        <button onClick={cerrar} className="btn-secundario h-12">
          Cancelar
        </button>
        <button onClick={() => listo(contado)} disabled={vacio} className="btn-primario h-12">
          Listo
        </button>
      </div>
    </Modal>
  );
}

/** Producto que el cafetín tiene y no está en el sistema: nombre, categoría, cuántas hay y precio */
function HojaProductoNuevo({ categorias, cerrar }: { categorias: { id: number; nombre: string }[]; cerrar: () => void }) {
  const [nombre, setNombre] = useState("");
  const [categoriaId, setCategoriaId] = useState("");
  const [hay, setHay] = useState("");
  const [precio, setPrecio] = useState("");
  const [guardando, setGuardando] = useState(false);
  const n = (v: string) => (v.trim() === "" ? NaN : Number(v));
  const listo =
    mayusculas(nombre).length >= 2 && categoriaId !== "" && Number.isInteger(n(hay)) && n(hay) >= 0 && Number.isFinite(n(precio)) && n(precio) > 0;

  async function guardar() {
    if (!listo || guardando) return;
    setGuardando(true);
    const r = await crearProductoArranque({ nombre, categoriaId: Number(categoriaId), unidades: n(hay), precio: n(precio) });
    setGuardando(false);
    if (!r.ok) return avisar(r.error, "error");
    avisar(r.mensaje);
    cerrar();
  }

  return (
    <Modal abierto onCerrar={() => !guardando && cerrar()} titulo="Producto que no está en la lista" subtitulo="Se crea solo para tu cafetín">
      <div className="grid gap-3">
        <label className="block">
          <span className="label">Nombre</span>
          <input value={nombre} onChange={(e) => setNombre(e.target.value.toUpperCase())} className="input uppercase" placeholder="Ej: GALLETA OREO" autoFocus />
        </label>
        <label className="block">
          <span className="label">Categoría</span>
          <select value={categoriaId} onChange={(e) => setCategoriaId(e.target.value)} className="input">
            <option value="">Elegir…</option>
            {categorias.map((c) => (
              <option key={c.id} value={c.id}>
                {c.nombre}
              </option>
            ))}
          </select>
        </label>
        <div className="grid grid-cols-2 gap-3">
          <label className="block">
            <span className="label">¿Cuántas hay?</span>
            <input inputMode="numeric" value={hay} onChange={(e) => setHay(e.target.value.replace(/\D/g, ""))} className="input h-12 text-center text-lg font-semibold" placeholder="0" />
          </label>
          <label className="block">
            <span className="label">Precio de venta (S/)</span>
            <input
              inputMode="decimal"
              value={precio}
              onChange={(e) => setPrecio(e.target.value.replace(",", ".").replace(/[^\d.]/g, ""))}
              className="input h-12 text-center text-lg font-semibold"
              placeholder="0.00"
            />
          </label>
        </div>
        <p className="text-xs text-suave">Por unidad. El costo y cómo se compra los completa administración.</p>
      </div>
      <div className="mt-5 grid grid-cols-2 gap-2">
        <button onClick={cerrar} disabled={guardando} className="btn-secundario h-12">
          Cancelar
        </button>
        <button onClick={guardar} disabled={!listo || guardando} className="btn-primario h-12">
          {guardando ? "Guardando..." : "Guardar"}
        </button>
      </div>
    </Modal>
  );
}
