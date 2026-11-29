import { supabaseUrl } from "@/lib/supabase/env";

/** Subscribable ICS feed (supabase/functions/calendar-feed) for one member.
 * The token is that member's secret link from my_calendar_feed_token(); the
 * feed has no other access control, since calendar apps can't send headers. */
export function calendarFeedUrl(token: string): string {
  const base = `${supabaseUrl.replace(".supabase.co", ".functions.supabase.co")}/calendar-feed`;
  return `${base}?token=${encodeURIComponent(token)}`;
}

/** Same feed, but as a webcal:// URI — tapping this (rather than a plain
 * https:// link) is what makes iOS/macOS Calendar and many Android calendar
 * apps recognize it as "subscribe to this calendar" and open their own
 * add-subscription screen directly, instead of just downloading/opening the
 * raw .ics text with no obvious next step. */
export function calendarWebcalUrl(token: string): string {
  return calendarFeedUrl(token).replace(/^https?:\/\//, "webcal://");
}
