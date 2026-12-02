export function isAllowedAuraluxeImportQuery(params: URLSearchParams): boolean {
  const tokens = params.getAll("token");
  const trackingSources = params.getAll("utm_source");
  return tokens.length === 1
    && (params.size === 1
      || (params.size === 2 && trackingSources.length === 1
        && trackingSources[0] === "chatgpt.com"));
}
