import { deepStrictEqual as assertEquals } from "node:assert/strict";
import { moderateLayer1 } from "./moderation.ts";

Deno.test("Layer 1: blocks spaced-out and delimited provider terms while allowing clean student text", async () => {
  const opts = {
    blockedTerms: ["whatsapp", "telegram", "instagram", "snapchat"],
    blockedDomains: ["wa.me", "t.me", "instagram.com"],
  };

  for (const spaced of [
    "add me on w h a t s a p p",
    "reach me via w.h.a.t.s.a.p.p please",
    "w-h-a-t-s-a-p-p me later",
    "w_h_a_t_s_a_p_p",
    "find me on t e l e g r a m",
    "my i n s t a g r a m is ready",
    "W H A T S A P P",
    "wh at sa pp",
  ]) {
    const res = await moderateLayer1(spaced, opts);
    assertEquals(res.allowed, false, `expected blocked for spaced provider: ${spaced}`);
  }

  // Clean student text must NOT false-positive
  for (const clean of [
    "TU Munich 2026 intake — looking for visa tips",
    "Great mentor! Very helpful with my residence permit and room 304 meetup.",
    "What a super helpful session, thanks a lot!",
    "Let's meet on 2026-12-15 at 14:30, postcode 10115, rent is 850 EUR.",
  ]) {
    const res = await moderateLayer1(clean, opts);
    assertEquals(res, { allowed: true }, `expected allowed for clean text: ${clean}`);
  }
});
