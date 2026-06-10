import { createFileRoute } from '@tanstack/react-router';
import Phase5TestPage from '@/pages/Phase5Test';

export const Route = createFileRoute('/_authenticated/phase5-test')({
  component: Phase5TestPage,
});
