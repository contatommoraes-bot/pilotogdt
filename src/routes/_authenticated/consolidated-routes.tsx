import { createFileRoute } from "@tanstack/react-router";
import ConsolidatedRoutesPage from "@/pages/ConsolidatedRoutes";

export const Route = createFileRoute("/_authenticated/consolidated-routes")({
  ssr: false,
  component: ConsolidatedRoutesPage,
});
