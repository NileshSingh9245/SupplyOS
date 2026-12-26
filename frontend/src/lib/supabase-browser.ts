import { createBrowserClient, isBrowser, parse as parseCookies } from "@supabase/ssr";

export function createBrowserSupabaseClient() {
  if (!isBrowser()) return null;

  return createBrowserClient(
    process.env.NEXT_PUBLIC_SUPABASE_URL!,
    process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY!,
    {
      cookies: {
        get(name: string) {
          if (typeof window === "undefined") return "";
          const cookie = parseCookies(document.cookie);
          return cookie[name];
        },
        set(name: string, value: string, options) {
          if (typeof window === "undefined") return;
          document.cookie = `${name}=${value}; Path=/; ${options?.secure ? "Secure; " : ""}${
            options?.sameSite ? `SameSite=${options.sameSite}; ` : ""
          }${options?.maxAge ? `Max-Age=${options.maxAge}; ` : ""}`;
        },
        remove(name: string, options) {
          if (typeof window === "undefined") return;
          document.cookie = `${name}=; Path=/; Expires=Thu, 01 Jan 1970 00:00:00 GMT;${
            options?.secure ? " Secure;" : ""
          }${options?.sameSite ? ` SameSite=${options.sameSite};` : ""}`;
        },
      },
    },
  );
}