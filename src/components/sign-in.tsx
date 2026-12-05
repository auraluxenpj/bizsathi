import { useEffect, useState } from 'react';
import { useNavigate } from '@tanstack/react-router';
import { useQueryClient } from '@tanstack/react-query';
import { ArrowUpRight, CheckCircle2, Eye, EyeOff, LockKeyhole, ShieldCheck, Sparkles } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { supabase, isSupabaseConfigured } from '@/integrations/supabase/client';
import { Input } from '@/components/ui/input';
import { isEmailLoginIdentifier } from '@/lib/login-identifier';
import { validateSignup } from '@/lib/signup-validation';
import { signInWithEmployeeId, signInWithMobile } from '@/lib/mobile-login.functions';
import { startInvitedEmailOtp } from '@/lib/team-access.functions';

type AuthAction = 'email' | 'recovery' | 'mobile' | 'employeeId' | 'google';

function authErrorMessage(error: unknown, action: AuthAction): string {
  const value = error && typeof error === 'object' ? error as { message?: string; code?: string; status?: number } : {};
  const message = (value.message || '').toLowerCase();
  const code = (value.code || '').toLowerCase();
  if (value.status === 429 || code.includes('rate_limit') || message.includes('security purposes') || message.includes('too many requests')) {
    const seconds = message.match(/after\s+(\d+)\s+seconds?/i);
    return seconds
      ? `For your security, please wait ${seconds[1]} seconds before requesting another email. Check your inbox and spam folder first.`
      : 'Too many requests were made. Please wait a minute before trying again.';
  }
  if (code === 'otp_disabled' || message.includes('otp_disabled')) {
    return 'Email sign-in is temporarily unavailable. Please use Employee ID or contact your BizSathi administrator.';
  }
  if (message.includes('invalid') && (message.includes('token') || message.includes('link')) || message.includes('one-time token not found')) {
    return 'This email code has expired or has already been used. Request a fresh code.';
  }
  if (message.includes('network') || message.includes('fetch')) {
    return 'We could not reach the sign-in service. Check your internet connection and try again.';
  }
  if (action === 'mobile') return 'Mobile number or password is incorrect. Check your details and try again.';
  if (action === 'employeeId') return 'Employee ID or password is incorrect. Check your details and try again.';
  if (action === 'google') return 'Google sign-in could not be completed. Please try again or use another sign-in method.';
  if (action === 'recovery') return 'We could not send the recovery email. Check the address and try again.';
  return 'We could not send your email code. Check the email address and try again.';
}

export function SignIn({ initialError = '' }: { initialError?: string }) {
  const navigate = useNavigate();
  const queryClient = useQueryClient();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState(initialError);
  const [pendingEmail, setPendingEmail] = useState('');
  const [signedIn, setSignedIn] = useState(false);
  const [mode, setMode] = useState<'login'|'signup'|'recovery'>('login');
  const [hasInvite, setHasInvite] = useState(false);
  const [email, setEmail] = useState('');
  const [mobile, setMobile] = useState('');
  const [fullName, setFullName] = useState('');
  const [identifier, setIdentifier] = useState('');
  const [message, setMessage] = useState('');
  const [loginMethod, setLoginMethod] = useState<'email'|'mobile'|'employeeId'>('email');
  const [otp, setOtp] = useState('');
  const [password, setPassword] = useState('');
  const [showPassword, setShowPassword] = useState(false);
  const [cooldown, setCooldown] = useState(0);

  useEffect(() => {
    if (initialError) setError(initialError);
  }, [initialError]);

  useEffect(() => {
    if (isSupabaseConfigured()) {
      supabase.auth.getUser().then(({ data }) => setSignedIn(Boolean(data.user))).catch(() => setSignedIn(false));
    }
    const hasTeamInvitation = Boolean(sessionStorage.getItem('bizsathi-team-token'));
    setHasInvite(Boolean(sessionStorage.getItem('bizsathi-invite') || hasTeamInvitation));
    // A secure HR invitation must enter the invitation-only onboarding flow,
    // never the normal email OTP login path (public signups remain disabled).
    if (hasTeamInvitation) setMode('signup');
  }, []);

  useEffect(() => {
    if (cooldown <= 0) return;
    const timer = window.setTimeout(() => setCooldown((current) => Math.max(0, current - 1)), 1000);
    return () => window.clearTimeout(timer);
  }, [cooldown]);

  function startCooldown() { setCooldown(30); }

  async function passwordLogin() {
    if (!isSupabaseConfigured()) return;
    setBusy(true); setError(''); setMessage('');
    try {
      const result = loginMethod === 'employeeId'
        ? await signInWithEmployeeId({ data: { employeeId: identifier.trim(), password } })
        : await signInWithMobile({ data: { mobile: identifier.trim(), password } });
      const { error } = await supabase.auth.setSession({ access_token: result.access_token, refresh_token: result.refresh_token });
      if (error) throw error;
      await queryClient.invalidateQueries();
      await navigate({ to: sessionStorage.getItem('bizsathi-team-token') ? '/join' : sessionStorage.getItem('bizsathi-invite') ? '/invite' : '/dashboard' });
    } catch (cause) {
      setError(authErrorMessage(cause, loginMethod === 'employeeId' ? 'employeeId' : 'mobile'));
    } finally { setBusy(false); }
  }

  async function verifyEmailCode() {
    if (!pendingEmail || !/^\d{6,8}$/.test(otp.trim())) { setError('Enter the verification code from your email.'); return; }
    setBusy(true); setError(''); setMessage('');
    try {
      const { data, error } = await supabase.auth.verifyOtp({
        email: pendingEmail,
        token: otp.trim(),
        type: 'email',
      });
      if (error) throw error;
      setPendingEmail(''); setOtp('');
      if (data.session) {
        setSignedIn(true);
        await queryClient.invalidateQueries();
        if (sessionStorage.getItem('bizsathi-team-token')) await navigate({ to: '/join' });
        else await navigate({ to: '/dashboard' });
      } else {
        setMessage('Email verified. You can now sign in.');
      }
    } catch (cause) {
      setError(authErrorMessage(cause, 'email'));
    } finally { setBusy(false); }
  }

  async function loginWithGoogle() {
    if (!isSupabaseConfigured()) return;
    setBusy(true); setError(''); setMessage('');
    try {
      const { error } = await supabase.auth.signInWithOAuth({
        provider: 'google',
        options: { redirectTo: `${window.location.origin}/auth` },
      });
      if (error) throw error;
    } catch (cause) {
      setError(authErrorMessage(cause, 'google'));
      setBusy(false);
    }
  }

  async function emailLogin() {
    if (!isSupabaseConfigured()) return;
    setBusy(true); setError(''); setMessage('');
    try {
      if (mode === 'recovery') {
        if (!isEmailLoginIdentifier(identifier)) throw new Error('Enter a valid email address.');
        const { error } = await supabase.auth.resetPasswordForEmail(identifier.trim().toLowerCase(), { redirectTo: `${window.location.origin}/reset-password` });
        if (error) throw error;
        startCooldown();
        setMessage('If this account exists, a recovery link has been sent. Check your inbox and spam folder.');
      } else {
        if (mode === 'signup') {
          if (!hasInvite) throw new Error('An invitation is required to create an account.');
          const values = validateSignup({ fullName, email, mobile });
          const teamToken = sessionStorage.getItem('bizsathi-team-token');
          if (!teamToken) throw new Error('Open the secure HR invitation link before creating your employee account.');
          await startInvitedEmailOtp({ data: { token: teamToken, email: values.email, fullName: values.full_name } });
          setPendingEmail(values.email);
          setOtp('');
          startCooldown();
          setMessage('Enter the one-time code sent to your email to verify your address and continue with your invitation.');
          return;
        } else {
          if (!isEmailLoginIdentifier(identifier)) throw new Error('Enter a valid email address.');
          const { error } = await supabase.auth.signInWithOtp({
            email: identifier.trim().toLowerCase(),
            options: {
              emailRedirectTo: `${window.location.origin}/auth`,
              shouldCreateUser: false,
            },
          });
          if (error) throw error;
          setPendingEmail(identifier.trim().toLowerCase());
          setOtp('');
          startCooldown();
          setMessage('A one-time sign-in code has been sent. Enter it below to access BizSathi.');
          return;
        }
      }
    } catch (cause) {
      setError(authErrorMessage(cause, mode === 'recovery' ? 'recovery' : 'email'));
    } finally { setBusy(false); }
  }

  const title = mode === 'recovery' ? 'Recover your account' : mode === 'signup' ? 'Join your team' : 'Sign in';
  const actionLabel = busy ? 'Please wait…' : mode === 'recovery' ? (cooldown ? `Try again in ${cooldown}s` : 'Send recovery link') : mode === 'signup' ? 'Send email verification code' : loginMethod !== 'email' ? 'Sign in securely' : (cooldown ? `Email sent · ${cooldown}s` : 'Email me a one-time code');

  return <main className="min-h-screen bg-[#f7f5f2] lg:grid lg:grid-cols-[minmax(0,1.05fr)_minmax(440px,.95fr)]">
    <aside className="relative hidden min-h-screen overflow-hidden bg-[#4b1728] px-12 py-12 text-white lg:flex lg:flex-col lg:justify-between xl:px-20">
      <div className="absolute inset-0 opacity-[0.12]" style={{ backgroundImage: 'radial-gradient(circle at 20% 20%, #f2d9c5 0, transparent 34%), radial-gradient(circle at 85% 80%, #d4a6a9 0, transparent 30%)' }} />
      <div className="relative">
        <img src="/brand/bizsathi-logo.svg" alt="BizSathi by Auraluxe" className="h-14 w-auto brightness-0 invert" />
      </div>
      <div className="relative max-w-xl pb-10">
        <div className="mb-6 inline-flex items-center gap-2 rounded-full border border-white/20 bg-white/10 px-4 py-2 text-sm text-white/85">
          <Sparkles className="h-4 w-4" /> Your business, in sync
        </div>
        <h2 className="text-4xl font-semibold leading-tight tracking-tight xl:text-5xl">Run your business with clarity.</h2>
        <p className="mt-5 max-w-md text-base leading-7 text-white/75">One workspace for your people, inventory, sales and accounts — built to keep everyday business moving.</p>
        <div className="mt-10 grid gap-4 text-sm text-white/85">
          <div className="flex items-center gap-3"><CheckCircle2 className="h-5 w-5 text-[#e7c9b5]" /> Connected business operations</div>
          <div className="flex items-center gap-3"><CheckCircle2 className="h-5 w-5 text-[#e7c9b5]" /> Access based on your role and business</div>
          <div className="flex items-center gap-3"><CheckCircle2 className="h-5 w-5 text-[#e7c9b5]" /> Secure access across desktop and mobile</div>
        </div>
      </div>
      <div className="relative flex items-center gap-2 text-xs text-white/55"><ShieldCheck className="h-4 w-4" /> Secure business access · BizSathi by Auraluxe</div>
    </aside>

    <section className="flex min-h-screen items-center justify-center px-4 py-8 sm:px-8">
      <div className="w-full max-w-md">
        <div className="mb-7 flex justify-center lg:hidden">
          <img src="/brand/bizsathi-logo.svg" alt="BizSathi by Auraluxe" className="h-14 w-auto" />
        </div>
        <div className="rounded-3xl border border-[#e9e2dc] bg-white p-6 shadow-[0_20px_60px_rgba(55,30,34,0.08)] sm:p-9">
          {signedIn ? <div className="space-y-4">
            <div className="mb-5 flex h-12 w-12 items-center justify-center rounded-2xl bg-emerald-50 text-emerald-700"><CheckCircle2 className="h-6 w-6" /></div>
            <h1 className="text-2xl font-semibold tracking-tight text-[#321b23]">You are signed in</h1>
            <p className="text-sm text-muted-foreground">Your BizSathi workspace is ready.</p>
            <Button className="h-12 w-full bg-[#641f37] hover:bg-[#4b1728]" size="lg" onClick={() => navigate({ to: '/dashboard' })}>Open dashboard <ArrowUpRight /></Button>
            <Button variant="outline" className="w-full" onClick={async () => { await queryClient.cancelQueries(); queryClient.clear(); await supabase.auth.signOut(); setSignedIn(false); await navigate({ to: '/auth', replace: true }); }}>Sign out</Button>
          </div> : <>
            <div className="mb-7">
              <div className="mb-3 inline-flex items-center gap-2 text-xs font-semibold uppercase tracking-[0.16em] text-[#8a5363]"><LockKeyhole className="h-3.5 w-3.5" /> Secure workspace access</div>
              <h1 className="text-2xl font-semibold tracking-tight text-[#321b23] sm:text-[1.8rem]">{title}</h1>
              <p className="mt-2 text-sm leading-6 text-[#766b6c]">{mode === 'recovery' ? 'We’ll help you get back into your BizSathi account.' : mode === 'signup' ? 'Use the email address linked to your team invitation.' : 'Sign in to continue to your business workspace.'}</p>
            </div>
            {pendingEmail ? <div className="space-y-4">
              <div className="rounded-2xl border border-emerald-100 bg-emerald-50 p-4 text-sm text-emerald-900"><CheckCircle2 className="mb-2 h-5 w-5" /><p className="font-medium">Enter your email code</p><p className="mt-1 break-all">{pendingEmail}</p><p className="mt-2 text-emerald-800">Check your inbox and spam folder for the one-time code.</p></div>
              <label className="block text-sm font-medium text-[#493b3e]">One-time code<Input className="mt-1.5 h-12 rounded-xl border-[#e6ded9] tracking-[0.25em]" inputMode="numeric" autoComplete="one-time-code" maxLength={8} required value={otp} onChange={e => setOtp(e.target.value.replace(/\D/g, '').slice(0,8))} /></label>
              <Button className="h-11 w-full bg-[#641f37] hover:bg-[#4b1728]" disabled={busy || otp.trim().length < 6} onClick={verifyEmailCode}>{busy ? 'Verifying…' : 'Verify code & continue'}</Button>
              <Button variant="outline" className="w-full" disabled={busy || cooldown > 0} onClick={async () => { setBusy(true); setError(''); try { if (mode === 'signup') { const token = sessionStorage.getItem('bizsathi-team-token'); if (!token) throw new Error('Open the secure HR invitation link again.'); await startInvitedEmailOtp({ data: { token, email: pendingEmail, fullName } }); } else { const { error } = await supabase.auth.signInWithOtp({ email: pendingEmail, options: { shouldCreateUser: false, emailRedirectTo: `${window.location.origin}/auth` } }); if (error) throw error; } startCooldown(); setMessage('A new one-time code has been requested. Check your inbox and spam folder.'); } catch (cause) { setError(authErrorMessage(cause, 'email')); } finally { setBusy(false); } }}>{busy ? 'Please wait…' : cooldown ? `Resend in ${cooldown}s` : 'Resend email code'}</Button>
              <Button variant="outline" className="w-full" onClick={() => { setIdentifier(pendingEmail); setPendingEmail(''); setOtp(''); setMode('login'); setMessage(''); setError(''); }}>Back to sign-in</Button>
            </div> : <form className="space-y-4" onSubmit={e => { e.preventDefault(); if (mode === 'login' && loginMethod !== 'email') { void passwordLogin(); } else { void emailLogin(); } }}>
              {mode === 'login' && <div className="grid grid-cols-3 gap-1 rounded-xl bg-[#f5f1ef] p-1" role="group" aria-label="Sign-in method">
                <button type="button" className={`rounded-lg px-3 py-2.5 text-sm font-medium transition-colors ${loginMethod === 'email' ? 'bg-white text-[#4b1728] shadow-sm' : 'text-[#766b6c] hover:text-[#321b23]'}`} aria-pressed={loginMethod === 'email'} onClick={() => { setLoginMethod('email'); setError(''); setMessage(''); }}>Email code</button>
                <button type="button" className={`rounded-lg px-3 py-2.5 text-sm font-medium transition-colors ${loginMethod === 'mobile' ? 'bg-white text-[#4b1728] shadow-sm' : 'text-[#766b6c] hover:text-[#321b23]'}`} aria-pressed={loginMethod === 'mobile'} onClick={() => { setLoginMethod('mobile'); setError(''); setMessage(''); }}>Mobile + password</button>
                <button type="button" className={`rounded-lg px-3 py-2.5 text-sm font-medium transition-colors ${loginMethod === 'employeeId' ? 'bg-white text-[#4b1728] shadow-sm' : 'text-[#766b6c] hover:text-[#321b23]'}`} aria-pressed={loginMethod === 'employeeId'} onClick={() => { setLoginMethod('employeeId'); setError(''); setMessage(''); }}>Employee ID</button>
              </div>}
              {mode === 'signup' ? <>
                <label className="block text-sm font-medium text-[#493b3e]">Full name<Input className="mt-1.5 h-12 rounded-xl border-[#e6ded9]" type="text" autoComplete="name" required minLength={2} maxLength={120} value={fullName} onChange={e => setFullName(e.target.value)} /></label>
                <label className="block text-sm font-medium text-[#493b3e]">Email<Input className="mt-1.5 h-12 rounded-xl border-[#e6ded9]" type="email" autoComplete="email" required maxLength={254} value={email} onChange={e => setEmail(e.target.value)} /></label>
                <label className="block text-sm font-medium text-[#493b3e]">Mobile number<Input className="mt-1.5 h-12 rounded-xl border-[#e6ded9]" type="tel" inputMode="numeric" autoComplete="tel" required maxLength={20} placeholder="96 / 97 / 98 series" value={mobile} onChange={e => setMobile(e.target.value)} /></label>
              </> : <>
                <label className="block text-sm font-medium text-[#493b3e]">{mode === 'recovery' ? 'Email address' : loginMethod === 'mobile' ? 'Mobile number' : loginMethod === 'employeeId' ? 'Employee ID' : 'Email address'}<Input className="mt-1.5 h-12 rounded-xl border-[#e6ded9]" type={mode === 'recovery' || loginMethod === 'email' ? 'email' : loginMethod === 'mobile' ? 'tel' : 'text'} inputMode={mode === 'login' && loginMethod === 'mobile' ? 'tel' : loginMethod === 'employeeId' ? 'text' : undefined} autoComplete="username" required maxLength={mode === 'login' && loginMethod !== 'email' ? 40 : 254} value={identifier} onChange={e => setIdentifier(e.target.value)} placeholder={mode === 'login' && loginMethod === 'mobile' ? '96 / 97 / 98 series' : loginMethod === 'employeeId' ? 'Enter your employee ID' : 'you@example.com'} /></label>
                {mode === 'login' && loginMethod !== 'email' && <label className="block text-sm font-medium text-[#493b3e]">Password<div className="relative mt-1.5"><Input className="h-12 rounded-xl border-[#e6ded9] pr-12" type={showPassword ? 'text' : 'password'} autoComplete="current-password" required minLength={8} maxLength={128} value={password} onChange={e => setPassword(e.target.value)} /><button type="button" className="absolute inset-y-0 right-3 flex items-center text-muted-foreground" aria-label={showPassword ? 'Hide password' : 'Show password'} onClick={() => setShowPassword(value => !value)}>{showPassword ? <EyeOff className="h-4 w-4" /> : <Eye className="h-4 w-4" />}</button></div></label>}
              </>}
              <Button className="h-12 w-full rounded-xl bg-[#641f37] text-sm font-semibold hover:bg-[#4b1728]" disabled={busy || !isSupabaseConfigured() || (cooldown > 0 && (mode === 'recovery' || (mode === 'login' && loginMethod === 'email')))}>{actionLabel}</Button>
              <div className="flex flex-wrap items-center justify-between gap-2 pt-1 text-sm">
                {(hasInvite || mode === 'signup') && <Button type="button" variant="link" className="h-auto p-0 text-[#6a2a40]" onClick={() => { setMode(mode === 'signup' ? 'login' : 'signup'); setError(''); setMessage(''); }}>{mode === 'signup' ? 'Already have an account?' : 'Join with an invitation'}</Button>}
                <Button type="button" variant="link" className="ml-auto h-auto p-0 text-[#6a2a40]" onClick={() => { setMode(mode === 'recovery' ? 'login' : 'recovery'); setError(''); setMessage(''); }}>{mode === 'recovery' ? 'Back to sign-in' : 'Forgot password?'}</Button>
              </div>
            </form>}
            {mode !== 'recovery' && !pendingEmail && <div className="mt-6">
              <div className="mb-4 flex items-center gap-3 text-xs text-[#9b9090]"><span className="h-px flex-1 bg-[#eee8e4]" />or continue with<span className="h-px flex-1 bg-[#eee8e4]" /></div>
              <Button variant="outline" className="h-12 w-full rounded-xl border-[#e6ded9] bg-white" disabled={busy || !isSupabaseConfigured()} onClick={loginWithGoogle}>Continue with Google</Button>
            </div>}
          </>}
          {error && <p role="alert" className="mt-5 rounded-xl border border-red-100 bg-red-50 px-3 py-3 text-sm leading-5 text-red-800">{error}</p>}
          {message && <p role="status" className="mt-5 rounded-xl border border-[#eee3e5] bg-[#faf6f6] px-3 py-3 text-sm leading-5 text-[#5e3342]">{message}</p>}
        </div>
        <p className="mt-5 text-center text-xs text-[#94898a]">Protected access for your business team · BizSathi by Auraluxe</p>
      </div>
    </section>
  </main>;
}
