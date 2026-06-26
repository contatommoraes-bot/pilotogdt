import { createFileRoute } from "@tanstack/react-router";
import TeamManagementPage from "@/pages/TeamManagement";

export const Route = createFileRoute("/_authenticated/team")({
  ssr: false,
  component: TeamManagementPage,
});
