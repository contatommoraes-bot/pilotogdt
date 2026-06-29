import { createFileRoute } from "@tanstack/react-router";
import MyOperationPage from "@/pages/MyOperation";

export const Route = createFileRoute("/_authenticated/my-operation")({
  ssr: false,
  component: MyOperationPage,
});
