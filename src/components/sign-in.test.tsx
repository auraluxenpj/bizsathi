import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { beforeEach, describe, expect, it, vi } from "vitest";

const authMocks = vi.hoisted(() => ({
  getUser: vi.fn(),
  signInWithOAuth: vi.fn(),
  signInWithOtp: vi.fn(),
  verifyOtp: vi.fn(),
  setSession: vi.fn(),
}));

vi.mock("@tanstack/react-router", () => ({
  useNavigate: () => vi.fn(),
}));

vi.mock("@/integrations/supabase/client", () => ({
  isSupabaseConfigured: () => true,
  supabase: { auth: authMocks },
}));

const mobileMocks = vi.hoisted(() => ({ signInWithMobile: vi.fn(), signInWithEmployeeId: vi.fn() }));
const invitationMocks = vi.hoisted(() => ({ startInvitedEmailOtp: vi.fn() }));
vi.mock("@/lib/mobile-login.functions", () => ({
  signInWithEmployeeId: mobileMocks.signInWithEmployeeId,
  signInWithMobile: mobileMocks.signInWithMobile,
}));
vi.mock("@/lib/team-access.functions", () => ({ startInvitedEmailOtp: invitationMocks.startInvitedEmailOtp }));

import { SignIn } from "./sign-in";

describe("SignIn Google OAuth", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    authMocks.getUser.mockResolvedValue({ data: { user: null } });
    authMocks.signInWithOAuth.mockResolvedValue({ data: { provider: "google", url: "https://accounts.google.com" }, error: null });
    authMocks.signInWithOtp.mockResolvedValue({ data: { user: null, session: null }, error: null });
    authMocks.verifyOtp.mockResolvedValue({ data: { user: { id: "user-1" }, session: { access_token: "access-token" } }, error: null });
    authMocks.setSession.mockResolvedValue({ data: { session: {} }, error: null });
    mobileMocks.signInWithMobile.mockResolvedValue({ access_token: 'access-token', refresh_token: 'refresh-token' });
    invitationMocks.startInvitedEmailOtp.mockResolvedValue({ ok: true });
    sessionStorage.clear();
  });

  it("starts Google OAuth through Supabase and returns to the auth route", async () => {
    const queryClient = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    render(
      <QueryClientProvider client={queryClient}>
        <SignIn />
      </QueryClientProvider>,
    );

    fireEvent.click(screen.getByRole("button", { name: "Continue with Google" }));

    await waitFor(() => {
      expect(authMocks.signInWithOAuth).toHaveBeenCalledWith({
        provider: "google",
        options: { redirectTo: expect.stringMatching(/\/auth$/) },
      });
    });
  });
});

describe("SignIn email OTP", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    authMocks.getUser.mockResolvedValue({ data: { user: null } });
    authMocks.signInWithOtp.mockResolvedValue({ data: { user: null, session: null }, error: null });
    authMocks.verifyOtp.mockResolvedValue({ data: { user: { id: "user-1" }, session: { access_token: "access-token" } }, error: null });
    sessionStorage.clear();
  });

  it("creates invited accounts with a passwordless email OTP", async () => {
    sessionStorage.setItem("bizsathi-team-token", "invite-token-123");
    const queryClient = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    render(
      <QueryClientProvider client={queryClient}>
        <SignIn />
      </QueryClientProvider>,
    );

    fireEvent.click(await screen.findByRole("button", { name: "Join with an invitation" }));
    fireEvent.change(screen.getByLabelText("Full name"), { target: { value: "Test Employee" } });
    fireEvent.change(screen.getByLabelText("Email"), { target: { value: "employee@example.com" } });
    fireEvent.change(screen.getByLabelText("Mobile number"), { target: { value: "9812345678" } });
    fireEvent.click(screen.getByRole("button", { name: "Send email verification code" }));

    await waitFor(() => {
      expect(invitationMocks.startInvitedEmailOtp).toHaveBeenCalledWith({
        data: { token: "invite-token-123", email: "employee@example.com", fullName: "Test Employee" },
      });
    });
    expect(screen.queryByLabelText("Password")).not.toBeInTheDocument();
    expect(screen.queryByLabelText("Confirm password")).not.toBeInTheDocument();
    expect(screen.getByRole("status")).toHaveTextContent("one-time code");
  });

  it("explains email rate limits instead of showing a generic login error", async () => {
    authMocks.signInWithOtp.mockResolvedValue({ data: { user: null, session: null }, error: { status: 429, code: "over_email_send_rate_limit", message: "For security purposes, you can only request this after 26 seconds." } });
    const queryClient = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    render(<QueryClientProvider client={queryClient}><SignIn /></QueryClientProvider>);
    fireEvent.change(screen.getByLabelText("Email address"), { target: { value: "owner@example.com" } });
    fireEvent.click(screen.getByRole("button", { name: "Email me a one-time code" }));
    expect(await screen.findByRole("alert")).toHaveTextContent("wait 26 seconds");
  });

  it("sends a passwordless email OTP and uses the BizSathi product name", async () => {
    const queryClient = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    render(
      <QueryClientProvider client={queryClient}>
        <SignIn />
      </QueryClientProvider>,
    );

    fireEvent.change(screen.getByLabelText("Email address"), { target: { value: "owner@example.com" } });
    fireEvent.click(screen.getByRole("button", { name: "Email me a one-time code" }));

    await waitFor(() => {
      expect(authMocks.signInWithOtp).toHaveBeenCalledWith({
        email: "owner@example.com",
        options: {
          emailRedirectTo: expect.stringMatching(/\/auth$/),
          shouldCreateUser: false,
        },
      });
    });
    expect(screen.getByRole("status")).toHaveTextContent("one-time sign-in code");
    fireEvent.change(await screen.findByLabelText("One-time code"), { target: { value: "123456" } });
    fireEvent.click(screen.getByRole("button", { name: "Verify code & continue" }));
    await waitFor(() => expect(authMocks.verifyOtp).toHaveBeenCalledWith({ email: "owner@example.com", token: "123456", type: "email" }));
  });
});


describe("SignIn mobile password", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    authMocks.getUser.mockResolvedValue({ data: { user: null } });
    authMocks.setSession.mockResolvedValue({ data: { session: {} }, error: null });
    mobileMocks.signInWithMobile.mockResolvedValue({ access_token: "access-token", refresh_token: "refresh-token" });
    sessionStorage.clear();
  });

  it("authenticates with Employee ID and password", async () => {
    mobileMocks.signInWithEmployeeId.mockResolvedValue({ access_token: "employee-access", refresh_token: "employee-refresh" });
    const queryClient = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    render(<QueryClientProvider client={queryClient}><SignIn /></QueryClientProvider>);
    fireEvent.click(await screen.findByRole("button", { name: "Employee ID" }));
    fireEvent.change(screen.getByLabelText("Employee ID"), { target: { value: "ALEMP0001" } });
    fireEvent.change(screen.getByLabelText("Password"), { target: { value: "StrongPass123" } });
    fireEvent.click(screen.getByRole("button", { name: "Sign in securely" }));
    await waitFor(() => {
      expect(mobileMocks.signInWithEmployeeId).toHaveBeenCalledWith({ data: { employeeId: "ALEMP0001", password: "StrongPass123" } });
      expect(authMocks.setSession).toHaveBeenCalledWith({ access_token: "employee-access", refresh_token: "employee-refresh" });
    });
  });

  it("authenticates by mobile number and password using the server function", async () => {
    const queryClient = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    render(
      <QueryClientProvider client={queryClient}>
        <SignIn />
      </QueryClientProvider>,
    );

    fireEvent.click(await screen.findByRole("button", { name: "Mobile + password" }));
    fireEvent.change(screen.getByLabelText("Mobile number"), { target: { value: "9812345678" } });
    fireEvent.change(screen.getByLabelText("Password"), { target: { value: "StrongPass123" } });
    fireEvent.click(screen.getByRole("button", { name: "Sign in securely" }));

    await waitFor(() => {
      expect(mobileMocks.signInWithMobile).toHaveBeenCalledWith({ data: { mobile: "9812345678", password: "StrongPass123" } });
      expect(authMocks.setSession).toHaveBeenCalledWith({ access_token: "access-token", refresh_token: "refresh-token" });
    });
  });
});
