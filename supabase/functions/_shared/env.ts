import { HttpError, type ErrorCode } from './errors.ts';

export type AiConfig =
  | { provider: 'gemini'; key: string; model: string }
  | { provider: 'openai'; key: string; model: string };

/// Resolves the selected provider. Throws ai_not_configured before any row is
/// read, so a misconfigured deployment never leaves a receipt half-processed.
export function aiConfig(): AiConfig {
  const provider = (Deno.env.get('AI_PROVIDER') ?? 'gemini').trim().toLowerCase();
  if (provider === 'gemini') {
    return {
      provider,
      key: requireEnv('GEMINI_API_KEY', 'ai_not_configured'),
      model: requireEnv('GEMINI_MODEL', 'ai_not_configured'),
    };
  }
  if (provider === 'openai') {
    return {
      provider,
      key: requireEnv('OPENAI_API_KEY', 'ai_not_configured'),
      model: requireEnv('OPENAI_MODEL', 'ai_not_configured'),
    };
  }
  throw new HttpError(500, 'ai_not_configured', `unknown AI_PROVIDER "${provider}"`);
}

export function requireEnv(name: string, code: ErrorCode = 'internal'): string {
  const value = Deno.env.get(name);
  if (!value) throw new HttpError(500, code, `${name} is not set`);
  return value;
}
