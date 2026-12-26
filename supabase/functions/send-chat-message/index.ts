import { createClient, type SupabaseClient } from "@supabase/supabase-js";
import {
  corsHeaders,
  extractBearerToken,
  jsonResponse,
} from "../_shared/edu-otp.ts";
import {
  buildCombinedModerationCandidates,
  moderateLayer1,
  moderateWithOpenAi,
  normalizeAttachmentFilenameForModeration,
  parseCsvSecret,
  type ModerationOptions,
  type ModerationResult,
  type OpenAiModerationInput,
} from "../_shared/moderation.ts";

export type ChatMessageKind = "dm" | "group";

export interface InsertMessageInput {
  kind: ChatMessageKind;
  target_id: string;
  sender_id: string;
  text: string;
  image_url?: string;
  pdf_name?: string;
  pdf_url?: string;
}

export interface SendChatMessageDeps {
  verifyJwt: (token: string) => Promise<string | null>;
  /** Per-isolate burst limiter invoked immediately after JWT verification (before body parse & DB authz). */
  checkBurstLimit: (uid: string) => boolean;
  isApprovedParticipant: (
    uid: string,
    kind: ChatMessageKind,
    targetId: string,
  ) => Promise<boolean>;
  /** Advisory DB-backed per-minute stored-message limit (atomic enforcement lives in Phase-B RPC). */
  checkRateLimit: (uid: string, kind: ChatMessageKind) => Promise<boolean>;
  /** Layer 1 (local OpenRedaction + Obscenity + denylists) checked on text and attachment filenames. */
  moderate: (text: string) => Promise<ModerationResult>;
  /** Layer 2 (OpenAI `omni-moderation-latest`) checked once after Layer 1 passes (text + optional signed image URL). */
  moderateLayer2: (input: OpenAiModerationInput) => Promise<ModerationResult>;
  /** Generates a short-lived signed URL for a validated `chat-attachments` object path (`<uid>/<filename>`). */
  createSignedImageUrl: (storagePath: string) => Promise<string | null>;
  insertMessage: (input: InsertMessageInput) => Promise<Record<string, unknown>>;
  allowedStorageOrigin?: string;
}

const MAX_BODY_BYTES = 16_384;
const MAX_DM_TEXT_LENGTH = 4000;
const MAX_GROUP_TEXT_LENGTH = 2000;
const MAX_PDF_NAME_LENGTH = 255;
const RATE_LIMIT_WINDOW_MS = 60_000;
const MAX_REQUESTS_PER_MINUTE = 30;
const MAX_STORED_MESSAGES_PER_MINUTE = 20;

const UUID_PATTERN =
  /^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$/;
const SAFE_ATTACHMENT_FILENAME_PATTERN = /^[A-Za-z0-9_-][A-Za-z0-9._-]*$/;
const AUTHENTICATED_CHAT_ATTACHMENTS_PREFIX = "/storage/v1/object/authenticated/chat-attachments/";

const inMemoryRequestTimestamps = new Map<string, number[]>();

export function checkInMemoryBurstLimit(uid: string, now = Date.now()): boolean {
  const cutoff = now - RATE_LIMIT_WINDOW_MS;
  const recent = (inMemoryRequestTimestamps.get(uid) ?? []).filter((ts) => ts >= cutoff);
  if (recent.length >= MAX_REQUESTS_PER_MINUTE) {
    inMemoryRequestTimestamps.set(uid, recent);
    return false;
  }
  recent.push(now);
  inMemoryRequestTimestamps.set(uid, recent);
  return true;
}

export type AttachmentUrlValidation =
  | { valid: true; folder: string; filename: string; objectPath: string }
  | { valid: false };

/**
 * Mirrors Migration 022's CHECK constraint & trigger folder check:
 * - Fail-closed when allowedOrigin is missing/invalid.
 * - HTTPS only, exact origin match, no query/hash, no percent-encoding, no "..".
 * - Path strictly /storage/v1/object/authenticated/chat-attachments/<sender_uuid>/<safe_file>.
 */
export function validateChatAttachmentUrl(
  rawUrl: string,
  allowedOrigin: string | undefined,
  senderUid: string,
): AttachmentUrlValidation {
  if (!allowedOrigin || rawUrl.includes("..") || rawUrl.includes("%")) {
    return { valid: false };
  }

  let parsed: URL;
  try {
    parsed = new URL(rawUrl);
  } catch {
    return { valid: false };
  }

  if (
    parsed.protocol !== "https:" ||
    parsed.origin !== allowedOrigin ||
    parsed.search !== "" ||
    parsed.hash !== "" ||
    parsed.href !== rawUrl
  ) {
    return { valid: false };
  }

  const path = parsed.pathname;
  if (!path.startsWith(AUTHENTICATED_CHAT_ATTACHMENTS_PREFIX)) {
    return { valid: false };
  }

  const remainder = path.slice(AUTHENTICATED_CHAT_ATTACHMENTS_PREFIX.length);
  const segments = remainder.split("/");
  if (segments.length !== 2) {
    return { valid: false };
  }

  const [folder, filename] = segments;
  const canonicalUid = senderUid.toLowerCase();
  if (
    !UUID_PATTERN.test(canonicalUid) ||
    folder !== canonicalUid ||
    !SAFE_ATTACHMENT_FILENAME_PATTERN.test(filename) ||
    filename.includes("..")
  ) {
    return { valid: false };
  }

  return { valid: true, folder, filename, objectPath: `${folder}/${filename}` };
}

function isPlainObject(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function parseOptionalString(
  obj: Record<string, unknown>,
  key: string,
): { ok: true; value: string | undefined } | { ok: false } {
  const raw = obj[key];
  if (raw === undefined || raw === null) {
    return { ok: true, value: undefined };
  }
  if (typeof raw !== "string") {
    return { ok: false };
  }
  const trimmed = raw.trim();
  return { ok: true, value: trimmed.length > 0 ? trimmed : undefined };
}

export function createSendChatMessageHandler(deps: SendChatMessageDeps) {
  return async (req: Request): Promise<Response> => {
    if (req.method === "OPTIONS") {
      return new Response("ok", { headers: corsHeaders });
    }
    if (req.method !== "POST") {
      return jsonResponse({ error: "Method not allowed" }, 405);
    }

    const token = extractBearerToken(req);
    if (!token) {
      return jsonResponse({ error: "Missing authorization token." }, 401);
    }

    let uid: string | null = null;
    try {
      uid = await deps.verifyJwt(token);
    } catch (err) {
      console.error("verifyJwt error:", err);
      return jsonResponse({ error: "Authentication check failed." }, 500);
    }
    if (!uid) {
      return jsonResponse({ error: "Invalid or expired session." }, 401);
    }

    // Burst limit immediately after JWT verification (before body parse & DB queries).
    if (!deps.checkBurstLimit(uid)) {
      return jsonResponse({ error: "Too many requests. Please slow down." }, 429);
    }

    const contentLengthHeader = req.headers.get("content-length");
    if (contentLengthHeader !== null) {
      const declaredBytes = Number(contentLengthHeader);
      if (Number.isFinite(declaredBytes) && declaredBytes > MAX_BODY_BYTES) {
        return jsonResponse({ error: "Request payload too large." }, 413);
      }
    }

    let rawText: string;
    try {
      rawText = await req.text();
    } catch {
      return jsonResponse({ error: "Could not read request body." }, 400);
    }
    if (new TextEncoder().encode(rawText).byteLength > MAX_BODY_BYTES) {
      return jsonResponse({ error: "Request payload too large." }, 413);
    }

    let rawBody: unknown;
    try {
      rawBody = JSON.parse(rawText);
    } catch {
      return jsonResponse({ error: "Invalid JSON body." }, 400);
    }
    if (!isPlainObject(rawBody)) {
      return jsonResponse({ error: "Request body must be a JSON object." }, 400);
    }

    // Explicitly ignore any sender_id supplied by the client; uid comes from JWT only.
    const kind = rawBody.kind;
    if (kind !== "dm" && kind !== "group") {
      return jsonResponse({ error: "Invalid kind; expected 'dm' or 'group'." }, 400);
    }

    if (typeof rawBody.target_id !== "string" || rawBody.target_id.trim().length === 0) {
      return jsonResponse({ error: "Missing or invalid target_id." }, 400);
    }
    const targetId = rawBody.target_id.trim();

    if (rawBody.text !== undefined && typeof rawBody.text !== "string") {
      return jsonResponse({ error: "Invalid text field." }, 400);
    }
    const text = (rawBody.text ?? "").trim();
    const maxTextLength = kind === "group" ? MAX_GROUP_TEXT_LENGTH : MAX_DM_TEXT_LENGTH;
    if (text.length > maxTextLength) {
      return jsonResponse({ error: "Message exceeds maximum length." }, 400);
    }

    const imageUrlParsed = parseOptionalString(rawBody, "image_url");
    const pdfNameParsed = parseOptionalString(rawBody, "pdf_name");
    const pdfUrlParsed = parseOptionalString(rawBody, "pdf_url");
    if (!imageUrlParsed.ok || !pdfNameParsed.ok || !pdfUrlParsed.ok) {
      return jsonResponse({ error: "Attachment fields must be strings." }, 400);
    }

    const imageUrl = imageUrlParsed.value;
    const pdfName = pdfNameParsed.value;
    const pdfUrl = pdfUrlParsed.value;
    const attachmentFilenamesToModerate: string[] = [];
    let validatedImageObjectPath: string | undefined;

    if (kind === "group") {
      if (imageUrl || pdfName || pdfUrl) {
        return jsonResponse({ error: "Attachments are not supported for group messages." }, 400);
      }
      if (text.length === 0) {
        return jsonResponse({ error: "Message text cannot be empty." }, 400);
      }
    } else {
      if ((pdfUrl && !pdfName) || (pdfName && !pdfUrl)) {
        return jsonResponse(
          { error: "pdf_url and pdf_name must be provided together." },
          400,
        );
      }
      if (pdfName && pdfName.length > MAX_PDF_NAME_LENGTH) {
        return jsonResponse({ error: "Attachment filename exceeds maximum length." }, 400);
      }
      if (imageUrl) {
        const imgCheck = validateChatAttachmentUrl(imageUrl, deps.allowedStorageOrigin, uid);
        if (!imgCheck.valid) {
          return jsonResponse({ error: "Invalid image attachment URL." }, 400);
        }
        validatedImageObjectPath = imgCheck.objectPath;
        attachmentFilenamesToModerate.push(imgCheck.filename);
      }
      if (pdfUrl) {
        const pdfCheck = validateChatAttachmentUrl(pdfUrl, deps.allowedStorageOrigin, uid);
        if (!pdfCheck.valid) {
          return jsonResponse({ error: "Invalid PDF attachment URL." }, 400);
        }
        attachmentFilenamesToModerate.push(pdfCheck.filename);
      }
      if (text.length === 0 && !imageUrl && !pdfUrl) {
        return jsonResponse({ error: "Message text or attachment is required." }, 400);
      }
    }

    // Run participant authorization and advisory DB rate-limit check in parallel to cut sequential
    // round-trips while preserving strict error precedence (403 authz always beats 429 rate limit
    // so non-participants cannot probe rate limits or the moderation filter).
    const [authOutcome, rateOutcome] = await Promise.allSettled([
      deps.isApprovedParticipant(uid, kind, targetId),
      deps.checkRateLimit(uid, kind),
    ]);

    if (authOutcome.status === "rejected") {
      console.error("isApprovedParticipant error:", authOutcome.reason);
      return jsonResponse({ error: "Could not verify chat permissions." }, 500);
    }
    if (!authOutcome.value) {
      return jsonResponse({ error: "Forbidden." }, 403);
    }

    if (rateOutcome.status === "rejected") {
      console.error("checkRateLimit error:", rateOutcome.reason);
      return jsonResponse({ error: "Could not verify rate limit." }, 500);
    }
    if (!rateOutcome.value) {
      return jsonResponse({ error: "Too many messages. Please slow down." }, 429);
    }

    // Server-side moderation (fail-closed) over text, pdf_name, and storage attachment basenames.
    const textsToCheck: string[] = [text];
    if (pdfName) {
      textsToCheck.push(pdfName);
      const normalizedPdfName = normalizeAttachmentFilenameForModeration(pdfName);
      if (normalizedPdfName && normalizedPdfName !== pdfName) {
        textsToCheck.push(normalizedPdfName);
      }
    }
    for (const storedFilename of attachmentFilenamesToModerate) {
      const normalizedFilename = normalizeAttachmentFilenameForModeration(storedFilename);
      const rawWithoutLeadingUuid = storedFilename.replace(
        /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}[_-]/i,
        "",
      );
      if (rawWithoutLeadingUuid) {
        textsToCheck.push(rawWithoutLeadingUuid);
      }
      if (normalizedFilename && normalizedFilename !== rawWithoutLeadingUuid) {
        textsToCheck.push(normalizedFilename);
      }
    }

    for (const candidate of buildCombinedModerationCandidates(textsToCheck)) {
      if (candidate.length === 0) continue;
      let modResult: ModerationResult;
      try {
        modResult = await deps.moderate(candidate);
      } catch (err) {
        console.error("Moderation fail-closed exception:", err);
        return jsonResponse(
          {
            code: "moderation_unavailable",
            error: "Moderation service unavailable. Please try again.",
          },
          503,
        );
      }
      if (!modResult.allowed) {
        if (modResult.code === "moderation_unavailable") {
          return jsonResponse(
            {
              code: "moderation_unavailable",
              error: "Moderation service unavailable. Please try again.",
            },
            503,
          );
        }
        return jsonResponse(
          {
            code: modResult.code,
            error: "Message blocked by safety filter.",
          },
          422,
        );
      }
    }

    // Layer 2 (OpenAI `omni-moderation-latest`, fail-closed): runs ONCE after Layer 1 passes,
    // covering message text (+ pdf_name) and any validated chat image attachment via a 60s signed URL.
    let signedImageUrl: string | undefined;
    if (validatedImageObjectPath) {
      try {
        const signed = await deps.createSignedImageUrl(validatedImageObjectPath);
        if (!signed) {
          return jsonResponse(
            {
              code: "moderation_unavailable",
              error: "Moderation service unavailable. Please try again.",
            },
            503,
          );
        }
        signedImageUrl = signed;
      } catch (err) {
        console.error(
          "Image signed URL fail-closed error:",
          err instanceof Error ? err.message : "unknown",
        );
        return jsonResponse(
          {
            code: "moderation_unavailable",
            error: "Moderation service unavailable. Please try again.",
          },
          503,
        );
      }
    }

    const layer2Text = [text, pdfName]
      .filter((part): part is string => typeof part === "string" && part.trim().length > 0)
      .join("\n");

    if (layer2Text.length > 0 || signedImageUrl) {
      let layer2Result: ModerationResult;
      try {
        layer2Result = await deps.moderateLayer2({
          ...(layer2Text.length > 0 ? { text: layer2Text } : {}),
          ...(signedImageUrl ? { imageUrl: signedImageUrl } : {}),
        });
      } catch (err) {
        console.error(
          "Layer 2 moderation fail-closed exception:",
          err instanceof Error ? err.message : "unknown",
        );
        return jsonResponse(
          {
            code: "moderation_unavailable",
            error: "Moderation service unavailable. Please try again.",
          },
          503,
        );
      }
      if (!layer2Result || typeof layer2Result.allowed !== "boolean") {
        return jsonResponse(
          {
            code: "moderation_unavailable",
            error: "Moderation service unavailable. Please try again.",
          },
          503,
        );
      }
      if (!layer2Result.allowed) {
        if (layer2Result.code === "moderation_unavailable") {
          return jsonResponse(
            {
              code: "moderation_unavailable",
              error: "Moderation service unavailable. Please try again.",
            },
            503,
          );
        }
        return jsonResponse(
          {
            code: layer2Result.code,
            error: "Message blocked by safety filter.",
          },
          422,
        );
      }
    }

    const insertInput: InsertMessageInput = {
      kind,
      target_id: targetId,
      sender_id: uid,
      text,
      ...(imageUrl ? { image_url: imageUrl } : {}),
      ...(pdfName ? { pdf_name: pdfName } : {}),
      ...(pdfUrl ? { pdf_url: pdfUrl } : {}),
    };

    try {
      const message = await deps.insertMessage(insertInput);
      return jsonResponse({ message }, 201);
    } catch (err) {
      console.error("insertMessage error:", err);
      return jsonResponse({ error: "Could not save message." }, 500);
    }
  };
}

export function createSupabaseDeps(
  admin: SupabaseClient,
  supabaseUrl: string,
  moderationOptions: ModerationOptions = {},
): SendChatMessageDeps {
  const parsedOrigin = new URL(supabaseUrl).origin;

  return {
    allowedStorageOrigin: parsedOrigin,
    checkBurstLimit: (uid: string) => checkInMemoryBurstLimit(uid),

    verifyJwt: async (token: string): Promise<string | null> => {
      const { data, error } = await admin.auth.getUser(token);
      if (error || !data?.user?.id) {
        return null;
      }
      return data.user.id;
    },

    isApprovedParticipant: async (
      uid: string,
      kind: ChatMessageKind,
      targetId: string,
    ): Promise<boolean> => {
      if (kind === "dm") {
        const [profileRes, threadRes] = await Promise.all([
          admin.from("profiles").select("status").eq("id", uid).maybeSingle(),
          admin.from("chat_threads").select("student_id, mentor_id").eq("id", targetId).maybeSingle(),
        ]);
        if (profileRes.error) throw profileRes.error;
        if (!profileRes.data || profileRes.data.status !== "approved") {
          return false;
        }
        if (threadRes.error) throw threadRes.error;
        const thread = threadRes.data;
        if (!thread || (thread.student_id !== uid && thread.mentor_id !== uid)) {
          return false;
        }
        const otherId = thread.student_id === uid ? thread.mentor_id : thread.student_id;
        const { data: otherProfile, error: otherError } = await admin
          .from("profiles")
          .select("status")
          .eq("id", otherId)
          .maybeSingle();
        if (otherError) {
          throw otherError;
        }
        return otherProfile?.status === "approved";
      }

      const [profileRes, memberRes] = await Promise.all([
        admin.from("profiles").select("status").eq("id", uid).maybeSingle(),
        admin
          .from("group_memberships")
          .select("status")
          .eq("group_id", targetId)
          .eq("user_id", uid)
          .maybeSingle(),
      ]);
      if (profileRes.error) throw profileRes.error;
      if (!profileRes.data || profileRes.data.status !== "approved") {
        return false;
      }
      if (memberRes.error) throw memberRes.error;
      return memberRes.data?.status === "approved";
    },

    checkRateLimit: async (uid: string, kind: ChatMessageKind): Promise<boolean> => {
      const oneMinuteAgo = new Date(Date.now() - RATE_LIMIT_WINDOW_MS).toISOString();
      const table = kind === "dm" ? "chat_messages" : "peer_group_messages";
      const { count, error } = await admin
        .from(table)
        .select("id", { count: "exact", head: true })
        .eq("sender_id", uid)
        .gte("created_at", oneMinuteAgo);
      if (error) {
        throw error;
      }
      return (count ?? 0) < MAX_STORED_MESSAGES_PER_MINUTE;
    },

    moderate: (text: string) => moderateLayer1(text, moderationOptions),

    moderateLayer2: (input: OpenAiModerationInput) =>
      moderateWithOpenAi(input, moderationOptions),

    createSignedImageUrl: async (storagePath: string): Promise<string | null> => {
      const { data, error } = await admin.storage
        .from("chat-attachments")
        .createSignedUrl(storagePath, 60);
      if (error || !data?.signedUrl) {
        return null;
      }
      return data.signedUrl;
    },

    // Wired to the service-role-only RPC that migration 025 will introduce.
    // Migration 025 contract: returns a single jsonb/row object (not an array).
    insertMessage: async (input: InsertMessageInput): Promise<Record<string, unknown>> => {
      const { data, error } = await admin.rpc("mod_insert_chat_message", {
        p_kind: input.kind,
        p_target_id: input.target_id,
        p_sender_id: input.sender_id,
        p_text: input.text,
        p_image_url: input.image_url ?? null,
        p_pdf_name: input.pdf_name ?? null,
        p_pdf_url: input.pdf_url ?? null,
      });
      if (error || !isPlainObject(data)) {
        throw error ?? new Error("mod_insert_chat_message returned invalid payload");
      }
      return data;
    },
  };
}

if (import.meta.main) {
  Deno.serve(async (req: Request) => {
    const supabaseUrl = Deno.env.get("SUPABASE_URL");
    const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if (!supabaseUrl || !serviceRoleKey) {
      return jsonResponse({ error: "Server configuration error" }, 500);
    }

    const moderationOptions: ModerationOptions = {
      blockedDomains: parseCsvSecret(Deno.env.get("MODERATION_BLOCKED_DOMAINS")),
      blockedTerms: parseCsvSecret(Deno.env.get("MODERATION_BLOCKED_TERMS")),
      openAiApiKey: Deno.env.get("OPENAI_API_KEY"),
    };

    const admin = createClient(supabaseUrl, serviceRoleKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });

    try {
      const handler = createSendChatMessageHandler(
        createSupabaseDeps(admin, supabaseUrl, moderationOptions),
      );
      return await handler(req);
    } catch (err) {
      console.error("send-chat-message configuration error:", err);
      return jsonResponse({ error: "Server configuration error" }, 500);
    }
  });
}
