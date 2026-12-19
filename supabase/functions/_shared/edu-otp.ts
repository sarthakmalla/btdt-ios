export const corsHeaders: Record<string, string> = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

export function jsonResponse(body: Record<string, unknown>, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      ...corsHeaders,
      "Content-Type": "application/json",
    },
  });
}

// Mirrors MentorVerifyView.academicInstitutionDomains in BTDT/AuthView.swift
const ACADEMIC_INSTITUTION_DOMAINS = new Set<string>([
  // Germany
  "tum.de",
  "mytum.de",
  "lmu.de",
  "rwth-aachen.de",
  // Switzerland
  "ethz.ch",
  "eth.ch",
  "epfl.ch",
  // Canada
  "utoronto.ca",
  "mcgill.ca",
  "ubc.ca",
  // Netherlands
  "tudelft.nl",
  "uva.nl",
  // Italy, Ireland, Belgium
  "unibo.it",
  "tcd.ie",
  "kuleuven.be",
]);

const ACADEMIC_TLD_REGEX = /^[a-z0-9-]+(?:\.[a-z0-9-]+)*\.(?:edu(?:\.[a-z]{2})?|ac\.[a-z]{2})$/;

export function normalizeEmail(raw: string): string {
  return raw.trim().toLowerCase();
}

export function isAcademicEmail(rawEmail: string): boolean {
  const email = normalizeEmail(rawEmail);
  if (!email || /\s/.test(email)) return false;
  const parts = email.split("@");
  if (parts.length !== 2) return false;
  const [local, domain] = parts;
  if (
    !local ||
    !domain ||
    !domain.includes(".") ||
    domain.startsWith(".") ||
    domain.endsWith(".") ||
    domain.includes("..")
  ) {
    return false;
  }

  if (ACADEMIC_TLD_REGEX.test(domain)) {
    return true;
  }

  return ACADEMIC_INSTITUTION_DOMAINS.has(domain);
}

export const MIN_OTP_PEPPER_LENGTH = 16;

export function getOtpPepper(): string {
  const pepper = Deno.env.get("EDU_OTP_PEPPER");
  if (!pepper || pepper.length < MIN_OTP_PEPPER_LENGTH) {
    throw new Error(
      `EDU_OTP_PEPPER must be configured and at least ${MIN_OTP_PEPPER_LENGTH} characters long.`,
    );
  }
  return pepper;
}

export function hasValidOtpPepper(): boolean {
  const pepper = Deno.env.get("EDU_OTP_PEPPER");
  return typeof pepper === "string" && pepper.length >= MIN_OTP_PEPPER_LENGTH;
}

export function isPlainObject(value: unknown): value is Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

export function generateSixDigitOtp(): string {
  // Rejection sampling avoids modulo bias across 0..999999
  const maxUnbiased = Math.floor(0x100000000 / 1_000_000) * 1_000_000;
  const buf = new Uint32Array(1);
  let value = 0;
  do {
    crypto.getRandomValues(buf);
    value = buf[0];
  } while (value >= maxUnbiased);
  return String(value % 1_000_000).padStart(6, "0");
}

export async function hashOtp(
  userId: string,
  eduEmail: string,
  code: string,
): Promise<string> {
  const pepper = getOtpPepper();
  const input = `${userId.toLowerCase()}:${normalizeEmail(eduEmail)}:${code.trim()}:${pepper}`;
  const bytes = new TextEncoder().encode(input);
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  return Array.from(new Uint8Array(digest))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

export function timingSafeEqualHex(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) {
    diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  }
  return diff === 0;
}

export function extractBearerToken(req: Request): string | null {
  const authHeader = req.headers.get("Authorization") ?? req.headers.get("authorization");
  if (!authHeader || !authHeader.startsWith("Bearer ")) return null;
  const token = authHeader.slice(7).trim();
  return token.length > 0 ? token : null;
}
