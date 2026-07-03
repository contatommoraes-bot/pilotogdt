import { defineTool } from "@lovable.dev/mcp-js";
import { z } from "zod";
import { supabaseForUser } from "../supabase";

export default defineTool({
  name: "list_technicians",
  title: "Listar técnicos",
  description:
    "Lista técnicos visíveis para o usuário autenticado, respeitando o escopo do perfil (RLS).",
  inputSchema: {
    search: z.string().optional().describe("Filtro por nome do técnico."),
    limit: z.number().int().min(1).max(200).optional().describe("Máximo de registros (padrão 50)."),
  },
  annotations: { readOnlyHint: true, idempotentHint: true, openWorldHint: false },
  handler: async ({ search, limit }, ctx) => {
    if (!ctx.isAuthenticated())
      return { content: [{ type: "text", text: "Não autenticado" }], isError: true };
    const sb = supabaseForUser(ctx);
    let q = sb
      .from("technicians")
      .select("id, technician_name, base_address, geocode_status, lat, lng")
      .order("technician_name", { ascending: true })
      .limit(limit ?? 50);
    if (search) q = q.ilike("technician_name", `%${search}%`);
    const { data, error } = await q;
    if (error)
      return { content: [{ type: "text", text: error.message }], isError: true };
    return {
      content: [{ type: "text", text: JSON.stringify(data, null, 2) }],
      structuredContent: { technicians: data ?? [] },
    };
  },
});
