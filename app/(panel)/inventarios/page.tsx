import type { Metadata } from "next";
import Link from "next/link";
import { ChevronRight, PackageCheck } from "lucide-react";
import { requerirSesion } from "@/lib/auth";
import { obtenerColegios, obtenerInventarios, obtenerUsuariosMapa, resumenInventario } from "@/lib/data";
import { fechaLarga, horaLima, hoyISO, mesActual, numero, rangoMes, soles } from "@/lib/format";
import { Encabezado } from "@/components/encabezado";
import { Vacio } from "@/components/ui";
import { BotonActivar, BotonQuitar } from "./activar";

export const metadata: Metadata = { title: "Inventarios" };

/** Inventarios físicos que hizo el personal: qué coincidió, qué faltó o sobró y cuánto vale */
export default async function PaginaInventarios({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  await requerirSesion(["ADMIN"]);
  const sp = await searchParams;
  const mes = typeof sp.mes === "string" && /^\d{4}-\d{2}$/.test(sp.mes) ? sp.mes : mesActual();
  const { desde, hasta } = rangoMes(mes);
  const colegios = await obtenerColegios(false);
  const colegio = colegios.find((c) => c.id === Number(sp.colegio)) ?? colegios[0];
  if (!colegio) return null;
  const hoy = hoyISO();
  const [inventarios, usuarios, proximos] = await Promise.all([
    obtenerInventarios({ desde, hasta, colegioId: colegio.id }),
    obtenerUsuariosMapa(),
    // Activados que vienen (o de hoy sin empezar), de todos los colegios
    obtenerInventarios({ desde: hoy }),
  ]);
  // En la tabla: los que ya se hicieron (con algo revisado)
  const filas = inventarios.filter((i) => i.items.length > 0).map((i) => ({ i, r: resumenInventario(i.items) }));
  const porHacer = proximos.filter((i) => i.items.length === 0).sort((a, b) => a.fecha.localeCompare(b.fecha));
  const nombreColegio = new Map(colegios.map((c) => [c.id, c.nombre]));
  const faltanteMes = filas.reduce((a, f) => a + f.r.faltante, 0);
  const sobranteMes = filas.reduce((a, f) => a + f.r.sobrante, 0);

  return (
    <div className="mx-auto max-w-[1400px]">
      <Encabezado
        titulo={`Inventarios · ${colegio.nombre}`}
        descripcion="Activa el inventario de un colegio para una fecha: solo ese día el personal puede revisar su almacén. Aquí ves qué coincidió y qué faltó o sobró."
        acciones={<BotonActivar colegios={colegios.map((c) => ({ id: c.id, nombre: c.nombre }))} colegioInicial={colegio.id} hoy={hoy} />}
      />

      {/* Activados que todavía no empiezan */}
      {porHacer.length > 0 && (
        <div className="card mb-4 overflow-hidden">
          <div className="border-b border-borde px-5 py-3">
            <p className="font-medium">Activados</p>
            <p className="text-xs text-suave">Ese día el personal verá el inventario en su panel.</p>
          </div>
          <ul className="divide-y divide-borde">
            {porHacer.map((i) => (
              <li key={i.id} className="flex items-center justify-between gap-3 px-5 py-3">
                <span>
                  <span className="font-medium first-letter:uppercase">{fechaLarga(i.fecha)}</span>
                  <span className="text-sm text-suave"> · {nombreColegio.get(i.colegio_id)}</span>
                </span>
                <span className="flex items-center gap-2">
                  <span className={`chip ${i.fecha === hoy ? "chip-info" : "chip-neutro"}`}>{i.fecha === hoy ? "Hoy · aún no empiezan" : "Programado"}</span>
                  <BotonQuitar id={i.id} fecha={i.fecha} />
                </span>
              </li>
            ))}
          </ul>
        </div>
      )}
      <div className="mb-4 flex flex-wrap items-center justify-between gap-3">
        <div className="flex gap-2 overflow-x-auto pb-1">
          {colegios.map((c) => (
            <Link
              key={c.id}
              href={`/inventarios?mes=${mes}&colegio=${c.id}`}
              className={`shrink-0 rounded-xl px-4 py-2 text-sm font-medium ${
                c.id === colegio.id ? "bg-panel text-white" : "border border-borde bg-white text-suave hover:text-tinta"
              }`}
            >
              {c.nombre}
            </Link>
          ))}
        </div>
        <form className="flex items-center gap-2">
          <input type="hidden" name="colegio" value={colegio.id} />
          <input type="month" name="mes" defaultValue={mes} className="input w-auto py-1.5" />
          <button className="btn-secundario py-1.5">Ver</button>
        </form>
      </div>

      <div className="card overflow-hidden">
        <div className="border-b border-borde px-5 py-4">
          <h2 className="font-medium">{colegio.nombre}</h2>
          <p className="text-xs text-suave">
            {filas.length} inventario{filas.length === 1 ? "" : "s"}
            {faltanteMes > 0 && ` · faltante ${soles(faltanteMes)} a costo`}
            {sobranteMes > 0 && ` · sobrante ${soles(sobranteMes)}`}
          </p>
        </div>
        {filas.length === 0 ? (
          <Vacio
            icono={<PackageCheck className="h-6 w-6" />}
            titulo="Sin inventarios este mes"
            texto="Activa un inventario: ese día el personal revisa su almacén y aquí aparece lo que coincidió y lo que no."
          />
        ) : (
          <div className="overflow-x-auto">
            <table className="tabla">
              <thead>
                <tr>
                  <th>Fecha</th>
                  <th className="text-right">Revisados</th>
                  <th className="text-right">Coinciden</th>
                  <th className="text-right">Con diferencia</th>
                  <th className="text-right">Faltante</th>
                  <th className="text-right">Sobrante</th>
                  <th>Resultado</th>
                  <th>Lo hizo</th>
                  <th />
                </tr>
              </thead>
              <tbody>
                {filas.map(({ i, r }) => (
                  <tr key={i.id}>
                    <td className="whitespace-nowrap">
                      <Link href={`/inventarios/${i.id}`} className="font-medium text-verde-700 first-letter:uppercase hover:underline">
                        {fechaLarga(i.fecha)}
                      </Link>
                    </td>
                    <td className="text-right tabular-nums">{numero(r.revisados)}</td>
                    <td className="text-right tabular-nums">{numero(r.coinciden)}</td>
                    <td className="text-right tabular-nums">{numero(r.conDiferencia)}</td>
                    <td className="text-right tabular-nums">{r.faltante > 0 ? soles(r.faltante) : "—"}</td>
                    <td className="text-right tabular-nums">{r.sobrante > 0 ? soles(r.sobrante) : "—"}</td>
                    <td>
                      {r.conDiferencia === 0 ? (
                        <span className="chip chip-exito">Todo coincide</span>
                      ) : (
                        <span className="chip chip-atencion">
                          {r.neto > 0 ? `Pérdida ${soles(r.neto)}` : r.neto < 0 ? `Sobró ${soles(-r.neto)}` : "Se compensa"}
                        </span>
                      )}
                    </td>
                    <td className="text-suave">
                      {i.usuario_id ? (usuarios.get(i.usuario_id)?.nombre ?? "—") : "—"}
                      <span className="block text-xs">{horaLima(i.updated_at)}</span>
                    </td>
                    <td className="w-8">
                      <Link href={`/inventarios/${i.id}`} className="text-suave hover:text-tinta" aria-label="Ver detalle">
                        <ChevronRight className="h-4 w-4" />
                      </Link>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </div>
      <p className="mt-3 px-1 text-xs text-suave">Faltante y sobrante a precio de costo. Lo que falta se descuenta de la ganancia del mes.</p>
    </div>
  );
}
