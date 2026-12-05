import { createFileRoute, Link, useNavigate } from '@tanstack/react-router';
import { useEffect, useState } from 'react';
import { useServerFn } from '@tanstack/react-start';
import { Button } from '@/components/ui/button';
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from '@/components/ui/card';
import { acceptTeamInvitation, previewTeamInvitation } from '@/lib/team-access.functions';
import { normalizeLoginMobile, normalizeVerifiedNepalMobile } from '@/lib/login-identifier';
import { supabase } from '@/integrations/supabase/client';
import { pageHead } from '@/lib/head';
import { verifiedContact } from '@/lib/signup-validation';
import { Input } from '@/components/ui/input';

export const Route = createFileRoute('/join')({
  head: () => pageHead('Join team', 'Accept your BizSathi Nepal team invitation.'),
  component: Join,
});

export function Join() {
  const navigate = useNavigate();
  const previewFn = useServerFn(previewTeamInvitation);
  const acceptFn = useServerFn(acceptTeamInvitation);

  const [token, setToken] = useState('');
  const [signedIn, setSignedIn] = useState(false);
  const [userId, setUserId] = useState('');
  const [emailConfirmed, setEmailConfirmed] = useState(false);
  const [currentPhone, setCurrentPhone] = useState('');
  const [currentPhoneConfirmed, setCurrentPhoneConfirmed] = useState(false);
  const [mobile, setMobile] = useState('');
  const [pendingPhone, setPendingPhone] = useState('');
  const [otp, setOtp] = useState('');
  const [phoneVerified, setPhoneVerified] = useState(false);
  const [newPassword, setNewPassword] = useState('');
  const [confirmPassword, setConfirmPassword] = useState('');
  const [passwordSet, setPasswordSet] = useState(false);
  const [scheduledJoiningDate, setScheduledJoiningDate] = useState('');
  const [acceptedScheduled, setAcceptedScheduled] = useState(false);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState('');
  const [details, setDetails] = useState<{
    businessName: string;
    branchName: string;
    roleName: string;
    jobTitle: string | null;
    inviterName: string;
    expiresAt: string;
    seatsLeft: number;
    inviteeMobileMasked: string | null;
    inviteeEmailMasked: string | null;
    hrOnboarding: boolean;
  } | null>(null);

  useEffect(() => {
    const hashToken = new URLSearchParams(window.location.hash.slice(1)).get('token');
    const stored = sessionStorage.getItem('bizsathi-team-token');
    const activeToken = hashToken || stored || '';

    if (hashToken) {
      sessionStorage.setItem('bizsathi-team-token', hashToken);
      history.replaceState(null, '', '/join');
    }
    setToken(activeToken);

    if (activeToken) {
      previewFn({ data: { token: activeToken } })
        .then((res) => {
          if (res.invitation) setDetails(res.invitation);
          else setMessage('This invitation link is invalid or has expired.');
        })
        .catch(() => setMessage('Could not verify invitation.'));
    }

    supabase.auth.getUser().then(({ data }) => {
      const user = data.user;
      setUserId(user?.id ?? '');
      setSignedIn(Boolean(user));
      setEmailConfirmed(Boolean(user?.email_confirmed_at));
      setCurrentPhone(user?.phone ?? '');
      setCurrentPhoneConfirmed(Boolean(user?.phone_confirmed_at));
      const signupMobile = typeof user?.user_metadata?.['mobile'] === 'string' ? user.user_metadata['mobile'] : '';
      if (signupMobile) setMobile(signupMobile);
    });
  }, [previewFn]);

  const normalizedMobile = normalizeVerifiedNepalMobile(mobile);
  const validNepalMobile = Boolean(normalizedMobile);

  const sendPhoneCode = async () => {
    if (!validNepalMobile || !normalizedMobile) {
      setMessage('Enter the Nepal mobile number that received this invitation.');
      return;
    }
    setBusy(true);
    setMessage('');
    try {
      if (currentPhoneConfirmed && normalizeLoginMobile(currentPhone) === normalizedMobile) {
        setPhoneVerified(true);
        setPendingPhone('');
        setMessage('Your invited mobile number is already verified.');
        return;
      }
      const e164 = `+977${normalizedMobile}`;
      const { data: auth } = await supabase.auth.getUser();
      if (!auth.user || auth.user.id !== userId || !auth.user.email_confirmed_at) throw new Error('Verification required');
      const { error } = await supabase.auth.updateUser({ phone: e164 });
      if (error) throw error;
      setPendingPhone(e164);
      setPhoneVerified(false);
      setOtp('');
      setMessage('A verification code has been sent by SMS. Enter it below to confirm this mobile number.');
    } catch {
      setMessage('The verification code could not be sent. Check the mobile number or try again later.');
    } finally {
      setBusy(false);
    }
  };

  const verifyPhoneCode = async () => {
    if (!pendingPhone || !/^\d{6,8}$/.test(otp.trim())) {
      setMessage('Enter the SMS verification code.');
      return;
    }
    setBusy(true);
    setMessage('');
    try {
      const requestedPhone = pendingPhone;
      const { error } = await supabase.auth.verifyOtp({
        phone: pendingPhone,
        token: otp.trim(),
        type: 'phone_change',
      });
      if (error) throw error;
      const { data: auth } = await supabase.auth.getUser();
      if (!verifiedContact(auth.user, userId, requestedPhone)) throw new Error('Contact not verified');
      setCurrentPhone(requestedPhone);
      setCurrentPhoneConfirmed(true);
      setPhoneVerified(true);
      setPendingPhone('');
      setMessage('Mobile number verified. You can now accept the invitation.');
    } catch {
      setMessage('That verification code is invalid or expired. Request a new code and try again.');
    } finally {
      setBusy(false);
    }
  };

  const handleAccept = async () => {
    if (!token || !phoneVerified || !details) return;
    if (details.hrOnboarding && (newPassword.length < 8 || newPassword.length > 128)) {
      setMessage('Set a password between 8 and 128 characters.');
      return;
    }
    if (details.hrOnboarding && newPassword !== confirmPassword) {
      setMessage('The password confirmation does not match.');
      return;
    }
    setBusy(true);
    setMessage('');
    try {
      const { data: auth } = await supabase.auth.getUser();
      if (!verifiedContact(auth.user, userId, mobile)) { setPhoneVerified(false); throw new Error('Confirm your email and invited mobile number before accepting.'); }
      if (details.hrOnboarding && !passwordSet) {
        const { error: passwordError } = await supabase.auth.updateUser({ password: newPassword });
        if (passwordError) throw passwordError;
        setPasswordSet(true);
      }
      const result = await acceptFn({ data: { token } });
      sessionStorage.removeItem('bizsathi-team-token');
      setToken('');
      if (result.statusCheckFailed) {
        setMessage('Your invitation was accepted, but we could not verify the activation status. Please contact Auraluxe HR before trying to sign in.');
        return;
      }
      if (result.onboarding?.onboarding_status === 'accepted') {
        const joiningDate = result.onboarding.joining_date as string;
        setScheduledJoiningDate(joiningDate);
        setAcceptedScheduled(true);
        setMessage('');
        return;
      }
      if (result.onboarding?.onboarding_status === 'blocked' || result.onboarding?.onboarding_status === 'revoked') {
        setMessage('Your invitation was accepted but HR needs to review the employee record before access can be activated. Please contact Auraluxe HR.');
        return;
      }
      setMessage('Invitation accepted. Your access is ready. Opening your workspace…');
      await navigate({ to: '/dashboard' });
    } catch (e) {
      setMessage(e instanceof Error ? e.message : 'Invitation could not be accepted. Confirm the invited mobile number matches this account.');
    } finally {
      setBusy(false);
    }
  };

  return (
    <main className="mx-auto max-w-lg px-6 py-16">
      <h1 className="brand text-3xl">Sutra by Auraluxe</h1>
      <Card className="mt-8">
        <CardHeader>
          <CardTitle>Team Invitation</CardTitle>
          <CardDescription>
            {details
              ? `You are invited to join ${details.businessName} (${details.branchName}) as ${details.roleName}.`
              : 'Open your invitation link to join the business.'}
          </CardDescription>
        </CardHeader>
        <CardContent className="space-y-4">
          {details && (
            <div className="rounded-md bg-muted p-3 text-sm space-y-1">
              <p><strong>Invited by:</strong> {details.inviterName}</p>
              {details.jobTitle && <p><strong>Position:</strong> {details.jobTitle.replace('_', ' ')}</p>}
              <p><strong>Invited email:</strong> {details.inviteeEmailMasked || 'Not available'}</p>
              <p><strong>Invited mobile:</strong> {details.inviteeMobileMasked || 'Not available'}</p>
              <p><strong>Remaining uses:</strong> {details.seatsLeft}</p>
            </div>
          )}

          {!signedIn ? (
            <Button asChild className="w-full">
              <Link to="/auth">Sign in or create account</Link>
            </Button>
          ) : !emailConfirmed ? (
            <p role="status" className="text-sm text-muted-foreground">
              Confirm your email address first. Open the confirmation email, then return to this invitation.
            </p>
          ) : (
            <>
              <label className="block text-sm">Invited Nepal mobile number
                <Input
                  className="mt-1 h-10 w-full rounded-md border bg-background px-3"
                  type="tel"
                  inputMode="tel"
                  autoComplete="tel"
                  placeholder="96 / 97 / 98 series (10 digits)"
                  value={mobile}
                  disabled={busy}
                  onChange={(e) => { setMobile(e.target.value); setPhoneVerified(false); setPendingPhone(''); setOtp(''); }}
                />
              </label>
              {!phoneVerified && !pendingPhone && (
                <Button className="w-full" disabled={busy || !details || !validNepalMobile} onClick={sendPhoneCode}>
                  {busy ? 'Please wait…' : currentPhoneConfirmed ? 'Check invited mobile number' : 'Send mobile verification code'}
                </Button>
              )}
              {pendingPhone && (
                <>
                  <label className="block text-sm">SMS verification code
                    <Input
                      className="mt-1 h-10 w-full rounded-md border bg-background px-3"
                      inputMode="numeric"
                      autoComplete="one-time-code"
                      maxLength={8}
                      value={otp}
                      onChange={(e) => setOtp(e.target.value.replace(/\D/g, ''))}
                    />
                  </label>
                  <Button className="w-full" disabled={busy || !otp.trim()} onClick={verifyPhoneCode}>
                    {busy ? 'Verifying…' : 'Verify mobile number'}
                  </Button>
                  <Button variant="outline" className="w-full" disabled={busy} onClick={sendPhoneCode}>Resend mobile verification code</Button>
                </>
              )}
              {phoneVerified && details.hrOnboarding && (
                <>
                  <p className="text-sm text-emerald-700">Mobile verified. Set your own password before accepting this HR invitation. Your password is stored securely by Supabase Auth, never in the HR record.</p>
                  <label className="block text-sm">Create password
                    <Input className="mt-1 h-10 w-full rounded-md border bg-background px-3" type="password" autoComplete="new-password" minLength={8} maxLength={128} value={newPassword} disabled={busy} onChange={(e) => { setNewPassword(e.target.value); setPasswordSet(false); }}/>
                  </label>
                  <label className="block text-sm">Confirm password
                    <Input className="mt-1 h-10 w-full rounded-md border bg-background px-3" type="password" autoComplete="new-password" minLength={8} maxLength={128} value={confirmPassword} disabled={busy} onChange={(e) => { setConfirmPassword(e.target.value); setPasswordSet(false); }}/>
                  </label>
                </>
              )}
              <Button className="w-full" disabled={busy || !token || !details || !phoneVerified || (Boolean(details?.hrOnboarding) && (newPassword.length < 8 || newPassword !== confirmPassword))} onClick={handleAccept}>
                {busy ? 'Please wait…' : details?.hrOnboarding ? (passwordSet ? 'Accept invitation' : 'Set password & accept invitation') : 'Accept & Join'}
              </Button>
              {acceptedScheduled && <div className="rounded-md border border-emerald-200 bg-emerald-50 p-3 text-sm text-emerald-900" role="status">
                <p className="font-semibold">Invitation accepted — access scheduled</p>
                <p className="mt-1">Your Auraluxe access will activate automatically on {scheduledJoiningDate}. You will not have dashboard access before your joining date.</p>
              </div>}
            </>
          )}

          {message && <p role="status" className="text-sm text-center text-muted-foreground">{message}</p>}
        </CardContent>
      </Card>
    </main>
  );
}
