"use client";

import { Map, Navigation } from "lucide-react";
import { useT } from "@/lib/i18n/store";

/** Waze navigation link to a written address or place name (opens the app on a phone, the web page elsewhere). */
export function wazeUrl(place: string) {
  return `https://waze.com/ul?q=${encodeURIComponent(place.trim())}&navigate=yes`;
}

/** Apple Maps search link for a written address or place name. */
export function appleMapsUrl(place: string) {
  return `https://maps.apple.com/?q=${encodeURIComponent(place.trim())}`;
}

/** "Navigate with Waze" and "Open in Maps" buttons for a place; renders nothing when there is no place. */
export function PlaceLinks({ place }: { place: string | null | undefined }) {
  const t = useT();
  if (!place || !place.trim()) return null;
  const linkClass =
    "inline-flex items-center gap-1.5 rounded-full border px-3 py-1 text-xs font-medium hover:bg-muted transition-colors";
  return (
    <div className="flex flex-wrap gap-2">
      <a href={wazeUrl(place)} target="_blank" rel="noopener noreferrer" className={linkClass}>
        <Navigation className="size-3.5" />
        {t("navigateWaze")}
      </a>
      <a href={appleMapsUrl(place)} target="_blank" rel="noopener noreferrer" className={linkClass}>
        <Map className="size-3.5" />
        {t("openInMaps")}
      </a>
    </div>
  );
}
