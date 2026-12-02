import { describe, expect, it } from "vitest";
import { isAllowedAuraluxeImportQuery } from "./auraluxe-import-trigger";

describe("Auraluxe one-shot import query validation", () => {
  it("accepts a token-only query", () => {
    expect(isAllowedAuraluxeImportQuery(new URLSearchParams("token=secret"))).toBe(true);
  });

  it("accepts the single trusted ChatGPT tracking parameter", () => {
    expect(isAllowedAuraluxeImportQuery(new URLSearchParams("token=secret&utm_source=chatgpt.com"))).toBe(true);
  });

  it("rejects unexpected query parameters", () => {
    expect(isAllowedAuraluxeImportQuery(new URLSearchParams("token=secret&utm_medium=chatgpt"))).toBe(false);
  });

  it("rejects duplicate tokens", () => {
    expect(isAllowedAuraluxeImportQuery(new URLSearchParams("token=one&token=two"))).toBe(false);
  });

  it("rejects duplicate tracking parameters", () => {
    expect(isAllowedAuraluxeImportQuery(new URLSearchParams("token=secret&utm_source=chatgpt.com&utm_source=chatgpt.com"))).toBe(false);
  });

  it("rejects an untrusted tracking source", () => {
    expect(isAllowedAuraluxeImportQuery(new URLSearchParams("token=secret&utm_source=other.example"))).toBe(false);
  });
});
