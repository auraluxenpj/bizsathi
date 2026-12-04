import { createFileRoute, Outlet, redirect } from '@tanstack/react-router';
import { supabase } from '@/integrations/supabase/client';
import { shouldAllowAuthenticatedRoute } from '@/lib/offline-auth';

export const Route = createFileRoute('/_authenticated')({
  ssr: false,
  beforeLoad: async () => {
    // Supabase stores the session locally. Read it before making a network-dependent
    // user validation request so a temporarily offline device is not sent to /auth.
    const { data: sessionData } = await supabase.auth.getSession();
    const session = sessionData.session;

    if (!shouldAllowAuthenticatedRoute({
      hasSession: Boolean(session),
      isOnline: navigator.onLine,
      hasValidatedUser: false,
    })) {
      throw redirect({ to: '/auth' });
    }

    // A locally persisted session is sufficient to enter the shell while offline.
    // Server functions and sensitive operations still perform their own validation.
    if (!navigator.onLine) return;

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
