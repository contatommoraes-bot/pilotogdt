import { createFileRoute } from '@tanstack/react-router';
import DailyRoutesPage from '@/pages/DailyRoutes';

export const Route = createFileRoute('/_authenticated/routes')({
  component: DailyRoutesPage,
});
