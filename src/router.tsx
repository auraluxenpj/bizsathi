import { QueryClient } from "@tanstack/react-query";
import { createRouter } from "@tanstack/react-router";
import { routeTree } from "./routeTree.gen";

export const getRouter = () => {
  const queryClient = new QueryClient();

  const router = createRouter({
    routeTree,
    context: { queryClient },
    scrollRestoration: true,
    // Keep route preloads warm briefly so revisiting a screen does not repeat
    // the same loader request immediately.
    defaultPreloadStaleTime: 15_000,
  });

  return router;
};
