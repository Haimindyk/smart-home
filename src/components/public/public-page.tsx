import Link from "next/link";

/** A page anyone can open without the family code (App Store privacy and support links). */
export function PublicPage({ title, updated, children }: { title: string; updated?: string; children: React.ReactNode }) {
  return (
    <main className="mx-auto w-full max-w-2xl flex-1 px-4 py-10 leading-relaxed">
      <Link href="/" className="text-sm text-muted-foreground hover:underline">
        K&amp;H
      </Link>
      <h1 className="mt-2 text-3xl font-bold">{title}</h1>
      {updated && <p className="mt-1 text-sm text-muted-foreground">עודכן: {updated}</p>}
      <div className="mt-8 grid gap-6 [&_h2]:text-xl [&_h2]:font-semibold [&_li]:ms-5 [&_li]:list-disc [&_p]:text-[15px] [&_section]:grid [&_section]:gap-2">
        {children}
      </div>
    </main>
  );
}
