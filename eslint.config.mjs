import { defineConfig, globalIgnores } from "eslint/config";
import nextVitals from "eslint-config-next/core-web-vitals";
import nextTs from "eslint-config-next/typescript";

export default defineConfig([
  ...nextVitals,
  ...nextTs,
  globalIgnores([
    ".next/**",
    "out/**",
    "build/**",
    "coverage/**",
    "next-env.d.ts",
    // Copie générée du worker MapLibre (scripts/copy-maplibre-worker.mjs).
    "public/maplibre/**",
    "src/lib/supabase/database.types.ts",
    // Edge Functions Supabase (Deno) : hors du projet Next.
    "supabase/functions/**",
  ]),
]);
