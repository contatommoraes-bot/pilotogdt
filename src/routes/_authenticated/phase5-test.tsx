import { createFileRoute } from '@tanstack/react-router';
import { useEffect } from 'react';
import { useNavigate } from '@tanstack/react-router';
import Phase5TestPage from '@/pages/Phase5Test';
import { useCurrentProfile } from '@/hooks/use-current-profile';

function Phase5Gated() {
  const { data: me, isLoading } = useCurrentProfile();
  const navigate = useNavigate();
  const isAdmin = me?.role === 'admin' && me?.status === 'active';
  useEffect(() => {
    if (!isLoading && !isAdmin) navigate({ to: '/routes' });
  }, [isLoading, isAdmin, navigate]);
  if (isLoading || !isAdmin) {
    return (
      <div className="flex min-h-screen items-center justify-center text-sm text-muted-foreground">
        Acesso não autorizado.
      </div>
    );
  }
  return <Phase5TestPage />;
}

export const Route = createFileRoute('/_authenticated/phase5-test')({
  component: Phase5Gated,
});
