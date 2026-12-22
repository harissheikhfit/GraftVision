import { describe, expect, it } from "vitest";

import { getSecurityEnvironment } from "./security";

const local = {
  APP_ENV: "local",
  NODE_ENV: "development",
};

describe("getSecurityEnvironment", () => {
  it("defaults to report-only mode", () => {
    expect(getSecurityEnvironment(local)).toEqual({ APP_ENV: "local", CSP_ENFORCE: false });
  });

  it("enables CSP enforcement only on an explicit true", () => {
    expect(getSecurityEnvironment({ ...local, CSP_ENFORCE: "true" }).CSP_ENFORCE).toBe(true);
    expect(getSecurityEnvironment({ ...local, CSP_ENFORCE: "false" }).CSP_ENFORCE).toBe(false);
  });

  it("rejects invalid boolean values (fail-closed)", () => {
    expect(() => getSecurityEnvironment({ ...local, CSP_ENFORCE: "yes" })).toThrowError();
    expect(() => getSecurityEnvironment({ ...local, CSP_ENFORCE: "sometimes" })).toThrowError();
  });

  it("carries the validated application environment", () => {
    expect(getSecurityEnvironment({ APP_ENV: "staging", NODE_ENV: "production" }).APP_ENV).toBe(
      "staging",
    );
  });
});
