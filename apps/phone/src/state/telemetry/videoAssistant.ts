import type { Counted } from "../../lib/telemetrySchema.ts";

export const VIDEO_ASSISTANT_COUNTS = {
  opened: "video_assistant_opened",
  gesture: "video_assistant_gestures",
  control: "video_assistant_controls",
} as const satisfies Record<string, Counted>;

export function countVideoAssistant(event: { action: string; isPrivate: boolean }, count: (field: Counted) => void) {
  if (event.isPrivate !== false || !Object.hasOwn(VIDEO_ASSISTANT_COUNTS, event.action)) return;
  count(VIDEO_ASSISTANT_COUNTS[event.action as keyof typeof VIDEO_ASSISTANT_COUNTS]);
}
