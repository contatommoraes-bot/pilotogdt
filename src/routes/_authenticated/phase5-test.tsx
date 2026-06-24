import { createFileRoute, redirect } from '@tanstack/react-router';

export const Route = createFileRoute('/_authenticated/phase5-test')({
  beforeLoad: () => {
    throw redirect({ to: '/routes' });
  },
  component: () => null,
});
