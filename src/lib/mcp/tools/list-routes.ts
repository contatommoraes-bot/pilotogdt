import { defineTool } from "@lovable.dev/mcp-js";
import { z } from "zod";
import { supabaseForUser } from "../supabase";

export default defineTool({
  name: "list_routes",
  title: "Listar rotas do dia",
  description:
    "Lista rotas de uma data específica (YYYY-MM-DD, padrão hoje) visíveis ao usuário autenticado.",
  inputSchema: {
    date: z
      .string()
      .regex(/^\d{4}-\d{2}-\d{2}$/)
      .optional()
      .describe("Data no formato YYYY-MM-DD. Padrão: hoje."),
    technician_id: z.string().uuid().optional().describe("Filtrar por técnico."),
  },
  annotations: { readOnlyHint: true, idempotentHint: true, openWorldHint: false },
  handler: async ({ date, technician_id }, ctx) => {
    if (!ctx.isAuthenticated())
      return { content: [{ type: "text", text: "Não autenticado" }], isError: true };
    const sb = supabaseForUser(ctx);
    const d = date ?? new Date().toISOString().slice(0, 10);
    let q = sb
      .from("routes")
      .select(
        "id, technician_id, route_date, status, calculated_distance_meters, calculated_duration_seconds, approved_at",
      )
      .eq("route_date", d)
      .limit(200);
    if (technician_id) q = q.eq("technician_id", technician_id);
    const { data, error } = await q;
    if (error)
      return { content: [{ type: "text", text: error.message }], isError: true };
    return {
      content: [{ type: "text", text: JSON.stringify(data, null, 2) }],
      structuredContent: { date: d, routes: data ?? [] },
    };
  },
});
