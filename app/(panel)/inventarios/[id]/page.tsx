import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";
import { ArrowLeft } from "lucide-react";
import { requerirSesion } from "@/lib/auth";
import { obtenerColegios, obtenerInventarios, obtenerProductosMapa, obtenerUsuariosMapa, resumenInventario } from "@/lib/data";
import { fechaLarga, horaLima, numero, soles } from "@/lib/format";
import { Inicial } from "@/components/ui";

export const metadata: Metadata = { title: "Inventario" };

/** Un inventario: cada producto con lo que decía el sistema, lo que había y cuánto vale la diferencia */
export default async function PaginaInventario({ params }: { params: Promise<{ id: string }> }) {
  await requerirSesion(["ADMIN"]);
  const id = Number((await params).id);
  if (!Number.isInteger(id) || id <= 0) notFound();
  const [inv] = await obtenerInventarios({ id });
  if (!inv) notFound();
  const [colegios, productos, usuarios] = await Promise.all([obtenerColegios(false), obtenerProductosMapa(), obtenerUsuariosMapa()]);
  const r = resumenInventario(inv.items);
  // Primero lo que más pesa (diferencia a costo), al final lo que coincidió
  const items = inv.items
    .map((x) => ({ ...x, nombre: productos.get(x.producto_id)?.nombre ?? "Producto", dif: x.contado - x.sistema }))
    .sort((a, b) => Math.abs(b.dif * b.costo_unitario) - Math.abs(a.dif * a.costo_unitario) || a.nombre.localeCompare(b.nombre));

  return (
    <div className="mx-auto max-w-[1200px]">
      <Link href={`/inventarios?colegio=${inv.colegio_id}&mes=${inv.fecha.slice(0, 7)}`} className="mb-4 inline-flex items-center gap-1.5 text-sm text-suave hover:text-tinta">
        <ArrowLeft className="h-4 w-4" /> Inventarios
      </Link>
      <div className="mb-6">
        <p className="text-sm text-suave">Inventario · {colegios.find((c) => c.id === inv.colegio_id)?.nombre}</p>
        <h1 className="text-2xl font-semibold tracking-tight first-letter:uppercase">{fechaLarga(inv.fecha)}</h1>
        <p className="mt-1 text-sm text-suave">
          {inv.usuario_id ? `Lo hizo ${usuarios.get(inv.usuario_id)?.nombre ?? ""} · ` : ""}
          {horaLima(inv.updated_at)} · el stock ya quedó con lo contado
        </p>
      </div>

      <div className="mb-6 grid grid-cols-2 gap-3 lg:grid-cols-5">
        {[
          { t: "Revisados", v: numero(r.revisados) },
          { t: "Coinciden", v: numero(r.coinciden) },
          { t: "Con diferencia", v: numero(r.conDiferencia) },
          { t: "Faltante (a costo)", v: soles(r.faltante) },
          { t: "Sobrante (a costo)", v: soles(r.sobrante) },
        ].map((x) => (
          <div key={x.t} className="card px-5 py-4">
            <p className="text-xs text-suave">{x.t}</p>
            <p className="mt-1 text-xl font-semibold tabular-nums">{x.v}</p>
          </div>
        ))}
      </div>

      <div className="card overflow-hidden">
        <div className="overflow-x-auto">
          <table className="tabla">
            <thead>
              <tr>
                <th>Producto</th>
                <th className="text-right">Decía el sistema</th>
                <th className="text-right">Había</th>
                <th className="text-right">Diferencia</th>
                <th className="text-right">A costo</th>
                <th className="text-right">A precio de venta</th>
              </tr>
            </thead>
            <tbody>
              {items.map((x) => (
                <tr key={x.producto_colegio_id}>
                  <td>
                    <span className="flex items-center gap-2.5">
                      <Inicial nombre={x.nombre} />
                      <span className="font-medium">{x.nombre}</span>
                    </span>
                  </td>
                  <td className="text-right tabular-nums">{numero(x.sistema)} unid.</td>
                  <td className="text-right tabular-nums">{numero(x.contado)} unid.</td>
                  <td className="text-right">
                    {x.dif === 0 ? (
                      <span className="chip chip-exito">Coincide</span>
                    ) : (
                      <span className="chip chip-atencion">
                        {x.dif < 0 ? "Faltan" : "Sobran"} {numero(Math.abs(x.dif))}
                      </span>
                    )}
                  </td>
                  <td className="text-right tabular-nums">{x.dif === 0 ? "—" : `${x.dif < 0 ? "−" : "+"}${soles(Math.abs(x.dif) * x.costo_unitario)}`}</td>
                  <td className="text-right tabular-nums text-suave">{x.dif === 0 ? "—" : `${x.dif < 0 ? "−" : "+"}${soles(Math.abs(x.dif) * x.precio)}`}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </div>
    </div>
  );
}
