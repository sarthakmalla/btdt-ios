import { handleVerifyRecoveryOtp } from "./handler.ts";

Deno.serve((req: Request) => handleVerifyRecoveryOtp(req));
