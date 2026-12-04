import { createFileRoute, Outlet, redirect } from '@tanstack/react-router';
import { supabase } from '@/integrations/supabase/client';
import { shouldAllowAuthenticatedRoute } from '@/lib/offline-auth';

export const Route = createFileRoute('/_authenticated')({
  ssr: false,
  beforeLoad: async () => {
    // A locally persisted session is enough to enter the shell while offline.
    const { data: sessionData } = await supabase.auth.getSession();
    const session = sessionData.session;

    if (!session) {
      throw redirect({ to: '/auth' });
    }

    // Server functions and sensitive operations still perform their own validation.
    if (!navigator.onLine) return;

    // Online access must be validated with Supabase before entering the app.
    const { data, error } = await supabase.auth.getUser();
    if (!shouldAllowAuthenticatedRoute({
      hasSession: Boolean(session),
      isOnline: navigator.onLine,
      hasValidatedUser: Boolean(data.user) && !error,
    })) {
      throw redirect({ to: '/auth' });
    }
  },
  component: Outlet,
});
