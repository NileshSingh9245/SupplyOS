import { createBrowserSupabaseClient } from "./supabase-browser";

export const SESSION_EXPIRED_EVENT = "supplyos:session-expired";

let sessionVersion = 0;

export function resetApiSession() {
  sessionVersion += 1;
}

export function getApiSessionVersion() {
  return sessionVersion;
}

export function expireSession() {
  if (typeof window !== "undefined") {
    window.dispatchEvent(new Event(SESSION_EXPIRED_EVENT));
  }
}

let sb: ReturnType<typeof createBrowserSupabaseClient> | null = null;

function getSupabase() {
  if (!sb) sb = createBrowserSupabaseClient();
  return sb;
}

interface RequestOptions {
  signal?: AbortSignal;
  headers?: Record<string, string>;
  params?: Record<string, string | number | boolean>;
  responseType?: "json" | "blob";
}

interface AxiosLikeResponse<T = unknown> {
  data: T;
  status: number;
  statusText: string;
  headers: Record<string, string>;
  config: any;
}

async function apiFetch<T = unknown>(
  method: "GET" | "POST" | "PUT" | "PATCH" | "DELETE",
  path: string,
  body?: unknown,
  options: RequestOptions = {},
): Promise<AxiosLikeResponse<T>> {
  const sb = getSupabase();
  if (!sb) throw new Error("Supabase client unavailable");

  let url = path.startsWith("http")
    ? path
    : `${process.env.NEXT_PUBLIC_SUPABASE_URL}/functions/v1${path}`;

  if (options.params) {
    const searchParams = new URLSearchParams();
    for (const [key, value] of Object.entries(options.params)) {
      searchParams.append(key, String(value));
    }
    const separator = url.includes("?") ? "&" : "?";
    url += `${separator}${searchParams.toString()}`;
  }

  const headers: Record<string, string> = {
    "Content-Type": "application/json",
    ...options.headers,
  };

  const { data: { session } } = await sb.auth.getSession();
  if (session) {
    headers["Authorization"] = `Bearer ${session.access_token}`;
  }

  const config = { method, url, headers, ...(body ? { data: body } : {}) };

  const response = await fetch(url, {
    method,
    headers,
    body: body ? JSON.stringify(body) : undefined,
    signal: options.signal,
  });

  if (!response.ok) {
    const errorBody = await response.json().catch(() => ({}));
    const error = new Error(errorBody?.error || `HTTP ${response.status}`);
    (error as any).status = response.status;
    (error as any).body = errorBody;
    (error as any).response = {
      data: errorBody,
      status: response.status,
      statusText: response.statusText,
      headers: Object.fromEntries(response.headers.entries()),
      config,
    };
    throw error;
  }

  if (response.status === 204) {
    return {
      data: null as unknown as T,
      status: 204,
      statusText: "No Content",
      headers: Object.fromEntries(response.headers.entries()),
      config,
    };
  }

  if (options.responseType === "blob") {
    const blob = await response.blob();
    return {
      data: blob as unknown as T,
      status: response.status,
      statusText: response.statusText,
      headers: Object.fromEntries(response.headers.entries()),
      config,
    };
  }

  const json = await response.json();
  return {
    data: json,
    status: response.status,
    statusText: response.statusText,
    headers: Object.fromEntries(response.headers.entries()),
    config,
  };
}

export const api = {
  defaults: {
    baseURL: process.env.NEXT_PUBLIC_SUPABASE_URL || "",
    headers: {
      "Content-Type": "application/json",
    },
    adapter: undefined as unknown,
    timeout: 30_000,
  },
  get: <T = unknown>(path: string, options?: RequestOptions) => apiFetch<T>("GET", path, undefined, options),
  post: <T = unknown>(path: string, body?: unknown, options?: RequestOptions) => apiFetch<T>("POST", path, body, options),
  put: <T = unknown>(path: string, body?: unknown, options?: RequestOptions) => apiFetch<T>("PUT", path, body, options),
  patch: <T = unknown>(path: string, body?: unknown, options?: RequestOptions) => apiFetch<T>("PATCH", path, body, options),
  delete: <T = unknown>(path: string, options?: RequestOptions) => apiFetch<T>("DELETE", path, undefined, options),
};

export function apiError(err: unknown): string {
  const anyErr = err as { status?: number; body?: { error?: string; detail?: unknown; message?: string }; message?: string; response?: { data?: { message?: string } } };
  if (anyErr?.body?.error) return anyErr.body.error;
  if (anyErr?.response?.data?.message) return anyErr.response.data.message;
  return anyErr?.message || "Something went wrong.";
}

export { createBrowserSupabaseClient as createSupabaseClient };