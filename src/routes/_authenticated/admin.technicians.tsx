import { createFileRoute } from "@tanstack/react-router";
import AdminTechniciansPage from "@/pages/AdminTechnicians";

export const Route = createFileRoute("/_authenticated/admin/technicians")({
  ssr: false,
  component: AdminTechniciansPage,
});
