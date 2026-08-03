import { createFileRoute } from "@tanstack/react-router";
import {
  isValidAutomaticImportToken,
  runAutomaticConnectImport,
} from "@/lib/import/automatic-connect.server";

export const Route = createFileRoute("/api/automatic-connect-import")({
  server: {
    handlers: {
      POST: async ({ request }) => {
        if (!(await isValidAutomaticImportToken(request.headers.get("authorization")))) {
          return Response.json({ error: "unauthorized" }, { status: 401 });
        }
        try {
          const result = await runAutomaticConnectImport();
          return Response.json({ status: result.status, batch_id: result.batchId });
        } catch {
          return Response.json({ error: "automatic_import_failed" }, { status: 500 });
        }
      },
    },
  },
});
