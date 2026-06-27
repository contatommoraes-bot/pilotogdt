import { createFileRoute } from "@tanstack/react-router";
import AccountPage from "@/pages/Account";

export const Route = createFileRoute("/_authenticated/account")({
  ssr: false,
  component: AccountPage,
});
