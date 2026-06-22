import { createFileRoute } from "@tanstack/react-router";
import UserManagementPage from "@/pages/UserManagement";

export const Route = createFileRoute("/_authenticated/users")({
  ssr: false,
  component: UserManagementPage,
});
