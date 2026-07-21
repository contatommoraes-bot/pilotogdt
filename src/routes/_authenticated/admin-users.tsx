import { createFileRoute } from "@tanstack/react-router";
import AdminUsersEssentialPage from "@/pages/AdminUsersEssential";

export const Route = createFileRoute("/_authenticated/admin-users")({
  ssr: false,
  component: AdminUsersEssentialPage,
});
