import { createFileRoute } from "@tanstack/react-router";
import DowntimeCodesPage from "@/pages/DowntimeCodes";

export const Route = createFileRoute("/_authenticated/downtime-codes")({
  ssr: false,
  component: DowntimeCodesPage,
});
