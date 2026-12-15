import { OpenRedaction } from "npm:openredaction@2";
import {
  englishDataset,
  englishRecommendedTransformers,
  RegExpMatcher,
  resolveConfusablesTransformer,
  skipNonAlphabeticTransformer,
} from "npm:obscenity@0.4";

export type ModerationCode = "pii_contact" | "profanity" | "moderation_unavailable";

export type ModerationResult =
  | { allowed: true }
  | { allowed: false; code: ModerationCode };

export interface ModerationOptions {
  /** Optional external domain deny-list loaded from server secrets (never hardcoded in git). */
  blockedDomains?: readonly string[];
  /** Optional external term deny-list loaded from server secrets (never hardcoded in git). */
  blockedTerms?: readonly string[];
}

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
 * Folds Unicode compatibility forms and confusable homoglyphs (e.g. Cyrillic lookalikes)
 * using Obscenity's built-in confusables table, and strips invisible format characters.
 */
function foldUnicodeAndConfusables(input: string): string {
  const confusables = resolveConfusablesTransformer();
  let out = "";
  for (const ch of input.normalize("NFKC")) {
    const code = ch.codePointAt(0);
    if (code === undefined) continue;
    const mapped = confusables.transform(code);
    if (mapped !== undefined) {
      out += String.fromCodePoint(mapped);
    }
  }
  return out.replace(/\p{Cf}/gu, "");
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
    .replace(/[_-]+/g, " ")
    .trim();
}

/**
 * Moderates message text using OpenRedaction (PII/contact info) and Obscenity (profanity),
 * plus optional env-supplied domain/term blocklists (never hardcoded in git).
 * Fail-closed: any runtime/library error returns { allowed: false, code: "moderation_unavailable" }.
 */
export async function moderateMessage(
  text: string,
  options: ModerationOptions = {},
): Promise<ModerationResult> {
  if (text.trim().length === 0) {
    return { allowed: true };
  }

  try {
    const folded = foldUnicodeAndConfusables(text);
    const normalized = normalizeForPiiDetection(folded);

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
    console.error("moderateMessage fail-closed error:", err);
    return { allowed: false, code: "moderation_unavailable" };
  }
}
