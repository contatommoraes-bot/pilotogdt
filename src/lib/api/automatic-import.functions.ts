import { createServerFn } from "@tanstack/react-start";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import { getLastValidAutomaticImport } from "@/lib/import/automatic-connect.server";

export const lastValidAutomaticImport = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async () => getLastValidAutomaticImport());
