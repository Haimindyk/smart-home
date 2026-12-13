import { supabaseUrl } from "@/lib/supabase/env";

/** URL of the calendar-feed Edge Function (see supabase/functions/calendar-feed)
 * — a subscribable ICS feed of the household calendar. Calendar apps can't sign
 * in, so the link carries the household's feed key (calendar_feed_key(), readable
 * by signed-in members only); without it the feed answers 404. */
export function calendarFeedUrl(key: string): string {
  return `${supabaseUrl.replace(".supabase.co", ".functions.supabase.co")}/calendar-feed?key=${encodeURIComponent(key)}`;
}

/** Same feed, but as a webcal:// URI — tapping this (rather than a plain
 * https:// link) is what makes iOS/macOS Calendar and many Android calendar
 * apps recognize it as "subscribe to this calendar" and open their own
 * add-subscription screen directly, instead of just downloading/opening the
 * raw .ics text with no obvious next step. */
export function calendarWebcalUrl(key: string): string {
  return calendarFeedUrl(key).replace(/^https?:\/\//, "webcal://");
}
