import { generateKeyPairSync } from "node:crypto";
import { availableParallelism } from "node:os";
import { cloudflareTest } from "@cloudflare/vitest-plugin";
import { defineConfig } from "vitest/config";

const testSecrets = {
  PRIM_API_KEY: "test-prim-key-0d6f1c",
  APP_TOKEN: "test-app-token-9b42ae",
  OWNER_TOKEN: "test-owner-token-5c71d0",
};

Object.assign(process.env, testSecrets);

/** The push key of Apple, faked with a key made at each run, for the tests of the Live Activities in the Cloudflare runtime: the other tests run with no push key, as a deploy may. */
const pushSecrets = {
  APNS_TEAM_ID: "TEAMID1234",
  APNS_BUNDLE_ID: "com.example.trains",
  APNS_SANDBOX_KEY_ID: "KEYID12345",
  APNS_SANDBOX_KEY: generateKeyPairSync("ec", { namedCurve: "P-256" }).privateKey.export({ type: "pkcs8", format: "pem" }).toString(),
};
const withPushKey = "test/cloudflare/**/*-with-push-key.test.ts";
/** Fails a test in which workerd ran an alarm of the server object on its own, where its error fails nothing. */
const alarmGuard = "test/cloudflare/alarm-guard.ts";

/**
 * No server test waits for the real clock: each wait is on a fake clock or on a condition, so a test takes only CPU.
 * On a busy Mac, a test gets a small share of a core (35 times slower than on an idle Mac in a failed merge),
 * so a limit near the time of a test measures the Mac, not the server.
 * So the limit of every test and hook only catches a hang: the heaviest test, under 1 s on an idle Mac, took up to 66 s when the run had a fiftieth of the CPU of a busy Mac.
 */
const hangGuard = { testTimeout: 120_000, hookTimeout: 120_000 };

export default defineConfig({
  test: {
    // With a worker per core, the suite's own workers took the CPU from each other: on a slow Mac, its imports took 20 times longer and its tests twice as long.
    // A quarter of the cores runs the suite as fast on an idle Mac, so at most that many test files run at once.
    maxWorkers: Math.max(2, Math.floor(availableParallelism() / 4)),
    projects: [
      {
        test: {
          ...hangGuard,
          name: "core",
          environment: "node",
          include: ["test/core/**/*.test.ts"],
        },
      },
      {
        plugins: [
          cloudflareTest({
            wrangler: { configPath: "./wrangler.jsonc" },
            miniflare: { bindings: testSecrets },
          }),
        ],
        test: {
          ...hangGuard,
          name: "cloudflare",
          setupFiles: [alarmGuard],
          include: ["test/cloudflare/**/*.test.ts"],
          exclude: [withPushKey],
        },
      },
      {
        plugins: [
          cloudflareTest({
            wrangler: { configPath: "./wrangler.jsonc" },
            miniflare: { bindings: { ...testSecrets, ...pushSecrets } },
          }),
        ],
        test: {
          ...hangGuard,
          name: "cloudflare-push",
          setupFiles: [alarmGuard],
          include: [withPushKey],
        },
      },
    ],
  },
});
