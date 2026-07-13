import { createFileRoute } from "@tanstack/react-router";
import ServiceGroupsPage from "@/pages/ServiceGroups";

export const Route = createFileRoute("/_authenticated/service-groups")({
  ssr: false,
  component: ServiceGroupsPage,
});
