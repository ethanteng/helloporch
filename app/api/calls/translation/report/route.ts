import { handleTranslationReport } from "../../../../../lib/family/usage-ledger.ts";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";
export const maxDuration = 15;
export async function POST(request: Request) { return handleTranslationReport(request); }
