import { handleSendRecoveryOtp } from "./handler.ts";

Deno.serve((req: Request) => handleSendRecoveryOtp(req));
