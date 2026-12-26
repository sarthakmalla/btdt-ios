import { OpenRedaction } from "npm:openredaction@2.0.4";
import {
  englishDataset,
  englishRecommendedTransformers,
  RegExpMatcher,
  resolveConfusablesTransformer,
  skipNonAlphabeticTransformer,
} from "npm:obscenity@0.4.6";

export type ModerationCode =
  | "pii_contact"
  | "profanity"
  | "unsafe_content"
  | "moderation_unavailable";

export type ModerationResult =
  | { allowed: true }
  | { allowed: false; code: ModerationCode };

export interface ModerationOptions {
  /** Optional external domain deny-list loaded from server secrets (never hardcoded in git). */
  blockedDomains?: readonly string[];
  /** Optional external term deny-list loaded from server secrets (never hardcoded in git). */
  blockedTerms?: readonly string[];
  /** OpenAI API key for Layer 2 (`omni-moderation-latest`). Missing/blank fails closed. */
  openAiApiKey?: string;
  /** Request timeout in milliseconds for OpenAI Moderation API (default: 3000ms). */
  openAiTimeoutMs?: number;
  /** Injectable fetch implementation for unit tests (defaults to globalThis.fetch). */
  fetchFn?: typeof fetch;
}

export interface OpenAiModerationInput {
  text?: string;
  imageUrl?: string;
}

const OPENAI_MODERATION_URL = "https://api.openai.com/v1/moderations";
const OPENAI_MODERATION_MODEL = "omni-moderation-latest";
const DEFAULT_OPENAI_TIMEOUT_MS = 3_000;

// OpenRedaction built-in entity types representing off-platform contact or PII.
// Excludes noisy non-contact types like NAME or DATE so normal student chat is not blocked.
const BLOCKED_PII_TYPES = new Set<string>([
  "EMAIL",
  "PHONE_UK_MOBILE",
  "PHONE_UK",
  "PHONE_US",
  "PHONE_INTERNATIONAL",
  "PHONE_LINE_NUMBER",
  "SOCIAL_MEDIA_HANDLE",
  "INSTAGRAM_USERNAME",
  "TIKTOK_USERNAME",
  "TWITTER_USER_ID",
  "TELEGRAM_USER_ID",
  "DISCORD_USER_ID",
  "REDDIT_USERNAME",
  "LINKEDIN_PROFILE",
  "URL_WITH_AUTH",
  "ADDRESS_STREET",
  "ADDRESS_PO_BOX",
]);

let cachedRedactor: OpenRedaction | null = null;
let cachedProfanityMatcher: RegExpMatcher | null = null;

function getRedactor(): OpenRedaction {
  if (!cachedRedactor) {
    cachedRedactor = new OpenRedaction({
      profile: "minimal",
      includeNames: false,
    });
  }
  return cachedRedactor;
}

function getProfanityMatcher(): RegExpMatcher {
  if (!cachedProfanityMatcher) {
    cachedProfanityMatcher = new RegExpMatcher({
      ...englishDataset.build(),
      blacklistMatcherTransformers: [
        ...(englishRecommendedTransformers.blacklistMatcherTransformers ?? []),
        skipNonAlphabeticTransformer(),
      ],
      whitelistMatcherTransformers: englishRecommendedTransformers.whitelistMatcherTransformers,
    });
  }
  return cachedProfanityMatcher;
}

/**
 * Returns a concise human-readable error message for a moderation block code.
 */
export function moderationErrorMessage(code: ModerationCode): string {
  switch (code) {
    case "pii_contact":
      return "Please keep contact details inside BTDT Safe-Chat.";
    case "profanity":
      return "Please keep language respectful.";
    case "unsafe_content":
      return "Content blocked by safety filter.";
    case "moderation_unavailable":
      return "Moderation service unavailable. Please try again.";
  }
}

/**
 * Folds Unicode compatibility forms and confusable homoglyphs (e.g. Cyrillic lookalikes)
 * using Obscenity's built-in confusables table, and strips invisible format/combining marks.
 */
function foldUnicodeAndConfusables(input: string): string {
  const confusables = resolveConfusablesTransformer();
  const cleaned = input
    .normalize("NFKC")
    .normalize("NFKD")
    .replace(/[\p{Cf}\p{Mn}\p{Me}]/gu, "");
  let out = "";
  for (const ch of cleaned) {
    const code = ch.codePointAt(0);
    if (code === undefined) continue;
    const mapped = confusables.transform(code);
    if (mapped !== undefined) {
      out += String.fromCodePoint(mapped);
    }
  }
  return out.replace(/[\p{Cf}\p{Mn}\p{Me}]/gu, "");
}

/**
 * Normalizes common text-level contact obfuscations (e.g. "[at]", "(dot)", "https://" prefix,
 * hyphenated phone digits) so OpenRedaction can classify them without hardcoded domain/word lists.
 */
function normalizeForPiiDetection(folded: string): string {
  const hasObfuscatedDot = /(?:\[\s*dot\s*\]|\(\s*dot\s*\)|\bdot\b)/i.test(folded);
  const withAt = folded.replace(
    /\s*(?:\[\s*at\s*\]|\(\s*at\s*\)|\bat\b)\s*/gi,
    (match) => {
      if (match.includes("[") || match.includes("(") || hasObfuscatedDot) {
        return "@";
      }
      return match;
    },
  );
  const withDot = withAt.replace(
    /\s*(?:\[\s*dot\s*\]|\(\s*dot\s*\)|\bdot\b)\s*/gi,
    (match) => {
      if (match.includes("[") || match.includes("(") || withAt.includes("@")) {
        return ".";
      }
      return match;
    },
  );
  return withDot
    .replace(/\bhttps?:\/\//gi, "")
    .replace(/(\d)-(\d)/g, "$1 $2");
}

function escapeRegExp(literal: string): string {
  return literal.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}

function matchesConfiguredDomain(normalizedLower: string, domains: readonly string[]): boolean {
  for (const raw of domains) {
    const domain = raw.trim().toLowerCase();
    if (!domain) continue;
    const pattern = new RegExp(`(?:^|[^a-z0-9-])${escapeRegExp(domain)}(?:$|[^a-z0-9-])`, "i");
    if (pattern.test(normalizedLower)) {
      return true;
    }
    const labels = domain.split(".");
    if (labels.length >= 2 && labels.every((l) => l.length >= 2 && /^[a-z0-9-]+$/i.test(l))) {
      const spacedDomain = labels
        .map((label) => [...label].map(escapeRegExp).join("\\s{0,2}"))
        .join("\\s{0,2}\\.\\s{0,2}");
      const spacedPattern = new RegExp(`(?:^|[^a-z0-9-])${spacedDomain}(?:$|[^a-z0-9-])`, "i");
      if (spacedPattern.test(normalizedLower)) {
        return true;
      }
    }
  }
  return false;
}

function matchesConfiguredTerm(foldedLower: string, terms: readonly string[]): boolean {
  for (const raw of terms) {
    const term = foldUnicodeAndConfusables(raw).trim().toLowerCase();
    if (!term) continue;
    const pattern = new RegExp(`(?:^|[^\\p{L}\\p{N}])${escapeRegExp(term)}(?:$|[^\\p{L}\\p{N}])`, "iu");
    if (pattern.test(foldedLower)) {
      return true;
    }
    if (/^[\p{L}\p{N}]{4,}$/u.test(term)) {
      const spacedBody = [...term].map(escapeRegExp).join("[\\s._\\-/*|·•]{0,3}");
      const spacedPattern = new RegExp(
        `(?:^|[^\\p{L}\\p{N}])${spacedBody}(?:$|[^\\p{L}\\p{N}])`,
        "iu",
      );
      if (spacedPattern.test(foldedLower)) {
        return true;
      }
    }
  }
  return false;
}

export function parseCsvSecret(raw: string | undefined): string[] {
  if (!raw) return [];
  return raw
    .split(",")
    .map((entry) => entry.trim())
    .filter((entry) => entry.length > 0);
}

export function normalizeAttachmentFilenameForModeration(filename: string): string {
  return filename
    .replace(/\.[a-z0-9]{1,8}$/i, "")
    .replace(/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}[_-]/i, "")
    .replace(/[_-]+/g, " ")
    .trim();
}

const UUID_TOKEN_PATTERN =
  /(?<![0-9a-f])[0-9a-f]{8}[- ][0-9a-f]{4}[- ][0-9a-f]{4}[- ][0-9a-f]{4}[- ][0-9a-f]{12}(?![0-9a-f])/gi;
const PHONE_CANDIDATE_PATTERN =
  /(?<![0-9])(?:\+|00)?(?:\(\d{1,4}\)|\d)(?:[\s.\-()_/,·•]{0,3}\d){7,14}(?![0-9])/g;
const ISO_OR_EURO_DATE_PATTERN =
  /^(?:\d{4}[-./]\d{1,2}[-./]\d{1,2}|\d{1,2}[-./]\d{1,2}[-./]\d{4})$/;

/**
 * Deterministic international, spaced-digit, underscore-separated, and letter-prefixed phone
 * backstop (e.g. `+49 176 12345678`, `0 1 7 6 1 2 3 4 5 6 7 8`, `0176_1234_5678`, `a017612345678`)
 * while allowing dates, years, postcodes, prices, and UUIDs.
 * Accepted SafeChat trade-off (R-1 F2): fails closed on arbitrary 10–15-digit numeric references
 * rather than letting unformatted phone numbers slip past moderation.
 */
function containsPhoneNumber(text: string): boolean {
  const withoutUuids = text.replace(UUID_TOKEN_PATTERN, " ");
  const matches = withoutUuids.match(PHONE_CANDIDATE_PATTERN);
  if (!matches) return false;
  for (const raw of matches) {
    const trimmed = raw.trim();
    if (ISO_OR_EURO_DATE_PATTERN.test(trimmed)) continue;
    const digits = trimmed.replace(/\D/g, "");
    const hasIntlPrefix = trimmed.startsWith("+") || trimmed.startsWith("00");
    const minDigits = hasIntlPrefix ? 9 : 10;
    if (digits.length >= minDigits && digits.length <= 15) {
      return true;
    }
  }
  return false;
}

/**
 * Layer 1 (local, <5ms): Moderates text using OpenRedaction (PII/contact info) and
 * Obscenity (profanity), plus optional env-supplied domain/term blocklists and a
 * deterministic international/spaced phone backstop.
 * Fail-closed: any runtime/library error returns { allowed: false, code: "moderation_unavailable" }.
 */
export async function moderateLayer1(
  text: string,
  options: ModerationOptions = {},
): Promise<ModerationResult> {
  if (text.trim().length === 0) {
    return { allowed: true };
  }

  try {
    const folded = foldUnicodeAndConfusables(text);
    const normalized = normalizeForPiiDetection(folded);

    if (containsPhoneNumber(folded) || containsPhoneNumber(normalized)) {
      return { allowed: false, code: "pii_contact" };
    }

    if (
      options.blockedDomains &&
      options.blockedDomains.length > 0 &&
      matchesConfiguredDomain(normalized.toLowerCase(), options.blockedDomains)
    ) {
      return { allowed: false, code: "pii_contact" };
    }

    const redactor = getRedactor();
    const candidates = normalized === text ? [text] : [text, normalized];
    for (const candidate of candidates) {
      const piiResult = await redactor.detect(candidate);
      const detections = piiResult?.detections;
      if (!Array.isArray(detections)) {
        return { allowed: false, code: "moderation_unavailable" };
      }

      const hasBlockedPii = detections.some(
        (d: { type?: unknown }) => typeof d?.type === "string" && BLOCKED_PII_TYPES.has(d.type),
      );
      if (hasBlockedPii) {
        return { allowed: false, code: "pii_contact" };
      }
    }

    const matcher = getProfanityMatcher();
    if (matcher.hasMatch(folded)) {
      return { allowed: false, code: "profanity" };
    }

    if (
      options.blockedTerms &&
      options.blockedTerms.length > 0 &&
      matchesConfiguredTerm(folded.toLowerCase(), options.blockedTerms)
    ) {
      return { allowed: false, code: "profanity" };
    }

    return { allowed: true };
  } catch (err) {
    console.error("moderateLayer1 fail-closed error:", err instanceof Error ? err.message : "unknown");
    return { allowed: false, code: "moderation_unavailable" };
  }
}

/**
 * Builds Layer 1 moderation candidates from multiple user-controlled fields (e.g.
 * booking `notes` + `slot_label`, or chat `text` + `pdf_name` / attachment basenames):
 * checks every non-empty field individually, plus pairwise combinations (both orders,
 * joined with `" "` and `""`) so PII or blocked terms split across fields cannot bypass Layer 1.
 */
export function buildCombinedModerationCandidates(
  fields: readonly (string | null | undefined)[],
): string[] {
  const candidates: string[] = [];
  const seen = new Set<string>();
  const pushUnique = (value: string) => {
    const trimmed = value.trim();
    if (trimmed.length > 0 && !seen.has(trimmed)) {
      seen.add(trimmed);
      candidates.push(trimmed);
    }
  };

  const nonEmptyFields: string[] = [];
  for (const field of fields) {
    if (typeof field !== "string") continue;
    const trimmed = field.trim();
    if (trimmed.length === 0) continue;
    nonEmptyFields.push(trimmed);
    pushUnique(trimmed);
  }

  for (let i = 0; i < nonEmptyFields.length; i++) {
    for (let j = i + 1; j < nonEmptyFields.length; j++) {
      const a = nonEmptyFields[i];
      const b = nonEmptyFields[j];
      pushUnique(`${a} ${b}`);
      pushUnique(`${a}${b}`);
      pushUnique(`${b} ${a}`);
      pushUnique(`${b}${a}`);
    }
  }

  return candidates;
}

export async function moderateFieldsLayer1(
  fields: readonly (string | null | undefined)[],
  options: ModerationOptions = {},
): Promise<ModerationResult> {
  const candidates = buildCombinedModerationCandidates(fields);
  for (const candidate of candidates) {
    const result = await moderateLayer1(candidate, options);
    if (!result.allowed) {
      return result;
    }
  }
  return { allowed: true };
}

/**
 * Layer 2 (OpenAI `omni-moderation-latest`): Multimodal safety check for text and/or
 * signed image URLs. Strictly fail-closed on missing API key, timeout, non-2xx, or malformed JSON.
 *
 * Note on OpenAI response shape: for a single multimodal content array (`input: [{type:"text"}, {type:"image_url"}]`),
 * `omni-moderation-latest` evaluates the combined payload and returns exactly 1 result object (`results.length === 1`).
 */
export async function moderateWithOpenAi(
  input: OpenAiModerationInput,
  options: ModerationOptions = {},
): Promise<ModerationResult> {
  // Check API key before the empty-input shortcut so a missing secret fails closed consistently.
  const apiKey = options.openAiApiKey?.trim();
  if (!apiKey) {
    console.error("moderateWithOpenAi fail-closed: OPENAI_API_KEY is missing");
    return { allowed: false, code: "moderation_unavailable" };
  }

  const items: Array<
    { type: "text"; text: string } | { type: "image_url"; image_url: { url: string } }
  > = [];

  if (typeof input.text === "string" && input.text.trim().length > 0) {
    items.push({ type: "text", text: input.text });
  }
  if (typeof input.imageUrl === "string" && input.imageUrl.trim().length > 0) {
    items.push({ type: "image_url", image_url: { url: input.imageUrl } });
  }
  if (items.length === 0) {
    return { allowed: true };
  }

  const timeoutMs =
    typeof options.openAiTimeoutMs === "number" && options.openAiTimeoutMs > 0
      ? options.openAiTimeoutMs
      : DEFAULT_OPENAI_TIMEOUT_MS;
  const fetchFn = options.fetchFn ?? fetch;

  const controller = new AbortController();
  const timerId = setTimeout(() => controller.abort(), timeoutMs);

  try {
    const res = await fetchFn(OPENAI_MODERATION_URL, {
      method: "POST",
      headers: {
        Authorization: `Bearer ${apiKey}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        model: OPENAI_MODERATION_MODEL,
        input: items,
      }),
      signal: controller.signal,
    });

    if (!res.ok) {
      await res.body?.cancel().catch(() => {});
      console.error("moderateWithOpenAi fail-closed: upstream HTTP status", res.status);
      return { allowed: false, code: "moderation_unavailable" };
    }

    const payload = await res.json();
    const results = payload?.results;
    if (
      !Array.isArray(results) ||
      results.length !== 1 ||
      typeof results[0] !== "object" ||
      results[0] === null ||
      typeof (results[0] as { flagged?: unknown }).flagged !== "boolean"
    ) {
      console.error("moderateWithOpenAi fail-closed: malformed response shape");
      return { allowed: false, code: "moderation_unavailable" };
    }

    if ((results[0] as { flagged: boolean }).flagged === true) {
      return { allowed: false, code: "unsafe_content" };
    }

    return { allowed: true };
  } catch (err) {
    const reason = err instanceof Error ? `${err.name}: ${err.message}` : "unknown";
    console.error("moderateWithOpenAi fail-closed error:", reason);
    return { allowed: false, code: "moderation_unavailable" };
  } finally {
    clearTimeout(timerId);
  }
}
