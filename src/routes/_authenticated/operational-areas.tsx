import { createFileRoute } from "@tanstack/react-router";
import OperationalAreasPage from "@/pages/OperationalAreas";

export const Route = createFileRoute("/_authenticated/operational-areas")({
  ssr: false,
  component: OperationalAreasPage,
});
