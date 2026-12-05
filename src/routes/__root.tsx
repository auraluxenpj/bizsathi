import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import {
  Outlet,
  Link,
  createRootRouteWithContext,
  useRouter,
  useRouterState,
  HeadContent,
  Scripts,
  type ErrorComponentProps,
} from "@tanstack/react-router";
import { useEffect, type ReactNode } from "react";

import appCss from "../styles.css?url";
import "../purchase-workflow-polish.css";
import { supabase, isSupabaseConfigured } from '@/integrations/supabase/client';
import { AppNavigation } from '@/components/app-navigation';
import { ScreenLockProvider } from '@/components/screen-lock';
import { lockOfflineVaults } from '@/lib/offline-vault';

function NotFoundComponent() {
  return (
    <div className="flex min-h-screen items-center justify-center bg-background px-4">
      <div className="max-w-md text-center">
        <h1 className="text-7xl font-bold text-foreground">404</h1>
        <h2 className="mt-4 text-xl font-semibold text-foreground">Page not found</h2>
        <p className="mt-2 text-sm text-muted-foreground">
          The page you're looking for doesn't exist or has been moved.
        </p>
        <div className="mt-6">
          <Link
            to="/"
            className="inline-flex items-center justify-center rounded-md bg-primary px-4 py-2 text-sm font-medium text-primary-foreground transition-colors hover:bg-primary/90"
          >
            Go home
          </Link>
        </div>
      </div>
    </div>
  );
}

function ErrorComponent({ error, reset }: ErrorComponentProps) {
  console.error(error);
  const router = useRouter();
  return (
    <div className="flex min-h-screen items-center justify-center bg-background px-4">
      <div className="max-w-md text-center">
        <h1 className="text-xl font-semibold tracking-tight text-foreground">
          This page didn't load
        </h1>
        <p className="mt-2 text-sm text-muted-foreground">
          Something went wrong on our end. You can try refreshing or head back home.
        </p>
        <div className="mt-6 flex flex-wrap justify-center gap-2">
          <button
            onClick={() => {
              router.invalidate();
              reset();
            }}
            className="inline-flex items-center justify-center rounded-md bg-primary px-4 py-2 text-sm font-medium text-primary-foreground transition-colors hover:bg-primary/90"
          >
            Try again
          </button>
          <a
            href="/"
            className="inline-flex items-center justify-center rounded-md border border-input bg-background px-4 py-2 text-sm font-medium text-foreground transition-colors hover:bg-accent"
          >
            Go home
          </a>
        </div>
      </div>
    </div>
  );
}

export const Route = createRootRouteWithContext<{ queryClient: QueryClient }>()({
  head: () => ({
    meta: [
      { charSet: "utf-8" },
      { name: "viewport", content: "width=device-width, initial-scale=1" },
      { title: "BizSathi by Auraluxe" },
      { name: "description", content: "BizSathi by Auraluxe brings billing, inventory, finance, people and operations together." },
      { name: "author", content: "Auraluxe" },
      { name: "theme-color", content: "#FFFFFF" },
      { name: "application-name", content: "BizSathi" },
      { name: "apple-mobile-web-app-title", content: "BizSathi" },
      { property: "og:title", content: "BizSathi by Auraluxe" },
      { property: "og:description", content: "Business management for billing, inventory, finance, people and operations." },
      { property: "og:type", content: "website" },
      { name: "twitter:card", content: "summary_large_image" },
    ],
    links: [
      {
        rel: "stylesheet",
        href: appCss,
      },
      { rel: "icon", href: "/icons/bizsathi-icon.svg", type: "image/svg+xml" },
      { rel: "apple-touch-icon", href: "/icons/bizsathi-icon.svg" },
      { rel: "manifest", href: "/manifest.webmanifest" },
      { rel: 'stylesheet', href: 'https://fonts.googleapis.com/css2?family=Inter:wght@400;500;600;700;800&family=Noto+Sans+Devanagari:wght@400;500;600;700&display=swap' },
    ],
  }),
  shellComponent: RootShell,
  component: RootComponent,
  notFoundComponent: NotFoundComponent,
  errorComponent: ErrorComponent,
});

function RootShell({ children }: { children: ReactNode }) {
  return (
    <html lang="en">
      <head>
        <HeadContent />
      </head>
      <body>
        {children}
        <Scripts />
      </body>
    </html>
  );
}

function RootComponent() {
  const { queryClient } = Route.useRouteContext();
  const router = useRouter();
  const pathname = useRouterState({ select: state => state.location.pathname });
  const workspace = ['/pos', '/quotations', '/purchase-orders', '/dashboard', '/businesses', '/profile', '/security', '/security-history', '/products', '/contacts', '/inventory', '/sales', '/purchases', '/cash-counters', '/accounting', '/expenses', '/parties', '/membership', '/notebook', '/bill-gallery', '/categories', '/expense-receipts', '/transactions', '/cash-bank', '/credit-reminder', '/reports', '/calculators', '/more', '/help', '/hrm', '/rental'].includes(pathname);
  useEffect(() => {
    if (!("serviceWorker" in navigator) || import.meta.env.DEV) return;
    navigator.serviceWorker.register("/sw.js", { scope: "/" }).catch((error) => {
      console.error("BizSathi service worker registration failed", error);
    });
  }, []);

  useEffect(() => {
    // Do not subscribe to auth until the public Supabase configuration is available.
    if (!isSupabaseConfigured()) {
      console.warn('[Supabase] Preview auth listener skipped: public connection variables are unavailable.');
      return;
    }
    if (new URLSearchParams(window.location.hash.slice(1)).get('type') === 'recovery') sessionStorage.setItem('bizsathi-recovery', 'true');
    const { data } = supabase.auth.onAuthStateChange(event => {
      if (event === 'PASSWORD_RECOVERY') { sessionStorage.setItem('bizsathi-recovery', 'true'); router.navigate({ to: '/reset-password' }); return; }
      if (event === 'SIGNED_OUT' || event === 'SIGNED_IN' || event === 'USER_UPDATED') lockOfflineVaults();
      if (event === 'SIGNED_OUT') { sessionStorage.removeItem('bizsathi-recovery'); sessionStorage.removeItem('bizsathi-invite'); queryClient.clear(); }
      if (!['SIGNED_IN', 'SIGNED_OUT', 'USER_UPDATED'].includes(event)) return;
      router.invalidate();
      if (event !== 'SIGNED_OUT') queryClient.invalidateQueries();
    });
    return () => data.subscription.unsubscribe();
  }, [router, queryClient]);

  return (
    <QueryClientProvider client={queryClient}>
      {/* Required: nested routes render here. Removing <Outlet /> breaks all child routes. */}
      {workspace ? <ScreenLockProvider><AppNavigation pathname={pathname}><Outlet /></AppNavigation></ScreenLockProvider> : <Outlet />}
    </QueryClientProvider>
  );
}
