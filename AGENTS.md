<!-- BEGIN:nextjs-agent-rules -->

## This is NOT the Next.js you know

This version has breaking changes — APIs, conventions, and file structure may all differ from your training data. Read the relevant guide in `node_modules/next/dist/docs/` (resolved from this file's directory; in monorepos the `next` package may not be visible from the repo root) before writing any code. Heed deprecation notices.

This block is written and re-added by `next dev` — verify at `node_modules/next/dist/server/lib/generate-agent-files.js`. Removing it from a diff only re-creates the uncommitted change; committing it with your work keeps the tree clean.

<!-- END:nextjs-agent-rules -->

## Review guidelines
- Scope every call, message, and phone record to its household and family; a
  caregiver in several families must never see or act on another's state.
- Call state: busy guards cover incoming and outgoing calls across families,
  accepting waits for the server's gate, and SIP/phone legs stay tracked until
  cleanup actually succeeds.
- Mobile lifecycle (iOS and Android): state survives activity recreation,
  rotation, backgrounding, and device lock; pending work (audio start, voicemail,
  preview, refresh) is cancelled when its screen or call ends.
- Bedside delivery: persist acknowledgements before deleting local media, retry
  failed acknowledgements, and keep items queued when reading them fails.
- Release metadata: bump the version on the target that actually ships, keep the
  privacy manifest in step with collected identifiers, and keep store
  descriptions in step with the build.
