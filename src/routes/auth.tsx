import { createFileRoute } from '@tanstack/react-router';
import { useEffect, useState } from 'react';
import { SignIn } from '@/components/sign-in';
import { supabase } from '@/integrations/supabase/client';
import { pageHead } from '@/lib/head';

export const Route = createFileRoute('/auth')({
  head: () => pageHead('Account sign-in', 'Sign in, create your BizSathi Nepal account, or recover your password.'),
  component: Auth,
});

function Auth() {
  const navigate = Route.useNavigate();
  const [accessError, setAccessError] = useState('');

  useEffect(() => {
    let active = true;

    async function completeSignIn() {
      const { data, error } = await supabase.auth.getUser();
      const user = data.user;
      if (error || !user?.email_confirmed_at) return;

      const isGoogleIdentity = user.app_metadata?.provider === 'google'
        || user.identities?.some((identity) => identity.provider === 'google');

      const hasPendingInvitation = Boolean(
        sessionStorage.getItem('bizsathi-team-token') || sessionStorage.getItem('bizsathi-invite'),
      );

      if (isGoogleIdentity && !hasPendingInvitation) {
        const { data: membership, error: membershipError } = await supabase
          .from('business_memberships')
          .select('business_id')
          .eq('user_id', user.id)
          .eq('status', 'active')
          .limit(1)
          .maybeSingle();

        if (membershipError || !membership) {
          await supabase.auth.signOut();
          if (active) {
            setAccessError('This Google account is not linked to an active BizSathi business account. Ask your business administrator to invite the email address already registered in BizSathi, then use that account to sign in.');
          }
          return;
        }
      }

      if (active) {
        navigate({
          to: sessionStorage.getItem('bizsathi-team-token')
            ? '/join'
            : sessionStorage.getItem('bizsathi-invite')
              ? '/invite'
              : '/dashboard',
          replace: true,
        });
      }
    }

    void completeSignIn();
    return () => { active = false; };
  }, [navigate]);

  return <SignIn initialError={accessError} />;
}
