import js from "@eslint/js";
import { defineConfig, globalIgnores } from "eslint/config";
import tseslint from "typescript-eslint";

export default defineConfig(
  globalIgnores(["node_modules/", ".wrangler/", "worker-configuration.d.ts"]),
  js.configs.recommended,
  tseslint.configs.strictTypeChecked,
  tseslint.configs.stylisticTypeChecked,
  {
    languageOptions: {
      parserOptions: {
        projectService: { allowDefaultProject: ["eslint.config.js", "vitest.config.ts"] },
        tsconfigRootDir: import.meta.dirname,
      },
    },
  },
  {
    files: ["src/core/**/*.ts"],
    rules: {
      "no-restricted-imports": [
        "error",
        {
          patterns: [
            {
              regex: "^(cloudflare|node):",
              message: "src/core is plain TypeScript: it runs on Cloudflare and on Node. Put the code that needs a platform in src/cloudflare/.",
            },
            {
              regex: "/cloudflare/",
              message: "src/core never depends on src/cloudflare: the dependencies point to the core.",
            },
          ],
        },
      ],
    },
  },
  {
    // The time limit of a test is one hang guard for the whole suite (vitest.config.ts): a limit of its own measures the Mac.
    files: ["test/**/*.ts"],
    rules: {
      "no-restricted-properties": [
        "error",
        { object: "vi", property: "waitUntil", message: "It gives up after a real time, which a busy Mac can pass: wait for the condition with no time limit of its own, as FakePrim.reach does." },
        { object: "vi", property: "waitFor", message: "It gives up after a real time, which a busy Mac can pass: wait for the condition with no time limit of its own, as FakePrim.reach does." },
      ],
      "no-restricted-syntax": [
        "error",
        {
          // it(...), it.skip(...), it.each(...)(...) and it.skipIf(...)(...) take the limit as a third argument; a hook as a second one.
          selector:
            "CallExpression:matches([callee.name=/^(it|test|describe)$/], [callee.object.name=/^(it|test|describe)$/], [callee.callee.object.name=/^(it|test|describe)$/])[arguments.length=3][arguments.2.type!=/Function/], CallExpression[callee.name=/^(beforeAll|beforeEach|afterAll|afterEach)$/][arguments.length=2]",
          message: "A test has no time limit of its own: the hang guard of vitest.config.ts covers every test, as a busy Mac slows them all.",
        },
        {
          selector:
            "CallExpression:matches([callee.name=/^(it|test|describe)$/], [callee.object.name=/^(it|test|describe)$/], [callee.callee.object.name=/^(it|test|describe)$/]) > ObjectExpression > Property[key.name='timeout']",
          message: "A test has no time limit of its own: the hang guard of vitest.config.ts covers every test, as a busy Mac slows them all.",
        },
      ],
    },
  },
  {
    files: ["eslint.config.js"],
    extends: [tseslint.configs.disableTypeChecked],
  },
);
