import { createFileRoute } from "@tanstack/react-router";
import TechniciansBasePage from "@/pages/TechniciansBase";

export const Route = createFileRoute("/_authenticated/technicians-base")({
  ssr: false,
  component: TechniciansBasePage,
});
