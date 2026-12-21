import { HttpError } from './errors.ts';
import type { AiConfig } from './env.ts';

export type Category = { id: string; name: string };

const TIMEOUT_MS = 60_000;

const RECEIPT_INSTRUCTIONS = `Read the receipt photo and return JSON only, in exactly this shape:
{"merchant": string|null, "date": "YYYY-MM-DD"|null, "total": number|null,
 "items": [{"name": string, "quantity": number|null, "price": number, "category_id": uuid|null}]}
- price is the printed line total, not the unit price.
- quantity is the printed quantity, or null when the receipt does not print one.
- Use null for anything not printed. Never invent items, totals or dates.
- category_id must be one of the given category ids, or null when unsure.`;

const SAVINGS_INSTRUCTIONS = `You are a personal finance advisor. Given aggregated spending
statistics, return JSON only, in exactly this shape:
{"suggestions": [{"title": string, "description": string,
 "suggestion_type": "alternative"|"other", "category_id": uuid|null,
 "estimated_saving": number, "period": "monthly"|"yearly"}]}
- Return 3 to 5 suggestions.
- estimated_saving is in the user's currency and must be realistic for the spend shown.
- category_id must be one of the given category ids, or null.
- Do not quote individual transactions.`;

export function extractReceipt(
  image: Uint8Array,
  mime: string,
  categories: Category[],
  config: AiConfig,
): Promise<unknown> {
  const prompt = `${RECEIPT_INSTRUCTIONS}

Expense categories: ${JSON.stringify(categories)}`;
  return ask(config, prompt, { image, mime });
}

export function suggestSavings(input: unknown, config: AiConfig): Promise<unknown> {
  return ask(config, `${SAVINGS_INSTRUCTIONS}

Data: ${JSON.stringify(input)}`);
}

async function ask(
  config: AiConfig,
  prompt: string,
  image?: { image: Uint8Array; mime: string },
): Promise<unknown> {
  const text = config.provider === 'gemini'
    ? await gemini(config, prompt, image)
    : await openai(config, prompt, image);
  return parseJson(text);
}

async function gemini(
  config: AiConfig,
  prompt: string,
  image?: { image: Uint8Array; mime: string },
): Promise<string> {
  const parts: unknown[] = [{ text: prompt }];
  if (image) {
    parts.push({ inline_data: { mime_type: image.mime, data: base64(image.image) } });
  }
  const res = await post(
    `https://generativelanguage.googleapis.com/v1beta/models/${config.model}:generateContent?key=${config.key}`,
    {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        contents: [{ parts }],
        generationConfig: { responseMimeType: 'application/json', temperature: 0 },
      }),
    },
  );
  const body = await res.json();
  const text = (body?.candidates?.[0]?.content?.parts ?? [])
    .map((part: { text?: string }) => part.text ?? '')
    .join('');
  if (!text) throw new HttpError(502, 'ai_failed', 'gemini returned no text');
  return text;
}

async function openai(
  config: AiConfig,
  prompt: string,
  image?: { image: Uint8Array; mime: string },
): Promise<string> {
  const content: unknown[] = [{ type: 'text', text: prompt }];
  if (image) {
    content.push({
      type: 'image_url',
      image_url: { url: `data:${image.mime};base64,${base64(image.image)}` },
    });
  }
  const res = await post('https://api.openai.com/v1/chat/completions', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${config.key}` },
    body: JSON.stringify({
      model: config.model,
      temperature: 0,
      response_format: { type: 'json_object' },
      messages: [{ role: 'user', content }],
    }),
  });
  const body = await res.json();
  const text = body?.choices?.[0]?.message?.content;
  if (typeof text !== 'string' || !text) {
    throw new HttpError(502, 'ai_failed', 'openai returned no text');
  }
  return text;
}

/// One retry on 429/5xx or a network error; anything else fails immediately.
async function post(url: string, init: RequestInit): Promise<Response> {
  for (let attempt = 0; ; attempt++) {
    let res: Response;
    try {
      res = await fetch(url, { ...init, signal: AbortSignal.timeout(TIMEOUT_MS) });
    } catch (error) {
      if (attempt === 0) continue;
      throw new HttpError(502, 'ai_failed', `provider request failed: ${error}`);
    }
    if (res.ok) return res;
    if (attempt === 0 && (res.status === 429 || res.status >= 500)) {
      await res.body?.cancel();
      continue;
    }
    throw new HttpError(502, 'ai_failed', `provider returned ${res.status}`);
  }
}

function parseJson(text: string): unknown {
  const cleaned = text.trim().replace(/^```(?:json)?\s*/i, '').replace(/```$/, '').trim();
  try {
    return JSON.parse(cleaned);
  } catch {
    throw new HttpError(502, 'ai_failed', 'model did not return valid JSON');
  }
}

function base64(bytes: Uint8Array): string {
  let binary = '';
  for (let i = 0; i < bytes.length; i += 0x8000) {
    binary += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
  }
  return btoa(binary);
}
