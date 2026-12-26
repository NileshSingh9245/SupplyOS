"use client";

import { create } from "zustand";
import { useEffect } from "react";
import { createBrowserSupabaseClient } from "./supabase-browser";

export type Role =
  | "super_admin"
  | "warehouse_manager"
  | "accountant"
  | "delivery_partner"
  | "customer";

export type PasswordChangeOutcome = "changed" | "unconfirmed" | "session-ended";

export interface AuthUser {
  id: string;
  tenant_id: string;
  email: string;
  full_name: string;
  role: Role;
  is_active: boolean;
}

interface AuthState {
  user: AuthUser | null | undefined;
  sessionVersion: number;
  bootstrapError: string | null;
  passwordChangeOutcome: PasswordChangeOutcome | null;
  bootstrap: () => Promise<void>;
  login: (email: string, password: string) => Promise<AuthUser>;
  changePassword: (currentPassword: string, newPassword: string) => Promise<void>;
  logout: () => Promise<void>;
  expire: (outcome?: PasswordChangeOutcome) => void;
}

export const useAuth = create<AuthState>((set, get) => {
  let operation = 0;
  let bootstrapInFlight: Promise<void> | null = null;
  let authController: AbortController | null = null;
  let supabase: ReturnType<typeof createBrowserSupabaseClient> | null = null;

  function getSupabase() {
    if (!supabase) supabase = createBrowserSupabaseClient();
    return supabase;
  }

  function setUser(user: AuthState["user"], passwordChangeOutcome: PasswordChangeOutcome | null = null) {
    const previous = get().user;
    const changed = previous?.id !== user?.id || previous?.tenant_id !== user?.tenant_id ||
      previous?.role !== user?.role || previous?.is_active !== user?.is_active;
    if (changed) {
      set({
        user,
        bootstrapError: null,
        passwordChangeOutcome,
        sessionVersion: get().sessionVersion + (changed ? 1 : 0),
      });
    } else {
      set({
        user,
        bootstrapError: null,
        passwordChangeOutcome,
      });
    }
  }

  function beginAuthRequest() {
    const current = ++operation;
    bootstrapInFlight = null;
    authController?.abort();
    const controller = new AbortController();
    authController = controller;
    return { current, controller };
  }

  return {
    user: undefined,
    sessionVersion: 0,
    bootstrapError: null,
    passwordChangeOutcome: null,
    bootstrap: async () => {
      if (authController) return Promise.resolve();
      if (bootstrapInFlight) return bootstrapInFlight;
      const current = operation;
      set({ bootstrapError: null });
      const sb = getSupabase();
      if (!sb) return;

      const request = (async () => {
        try {
          const { data: { user }, error } = await sb.auth.getUser();
          if (error || !user) {
            if (current === operation) setUser(null);
            return;
          }
          const { data: profile } = await sb
            .from("profiles")
            .select("tenant_id, role, email, full_name, is_active")
            .eq("id", user.id)
            .single();

          if (current === operation && profile) {
            setUser({
              id: user.id,
              tenant_id: profile.tenant_id,
              email: profile.email,
              full_name: profile.full_name,
              role: profile.role as Role,
              is_active: profile.is_active,
            });
          }
        } catch (error) {
          if (current !== operation) return;
          set({ bootstrapError: error instanceof Error ? error.message : "Bootstrap failed" });
        }
      })().finally(() => {
        if (bootstrapInFlight === request) bootstrapInFlight = null;
      });
      bootstrapInFlight = request;
      return request;
    },
    login: async (email, password) => {
      const { current, controller } = beginAuthRequest();
      setUser(undefined);
      try {
        const sb = getSupabase();
        if (!sb) throw new Error("Supabase client unavailable");

        const { data, error } = await sb.auth.signInWithPassword({
          email,
          password,
        });

        if (error) throw error;
        if (current !== operation) throw new Error("Session changed.");

        const { data: profile } = await sb
          .from("profiles")
          .select("tenant_id, role, email, full_name, is_active")
          .eq("id", data.user.id)
          .single();

        if (current !== operation) throw new Error("Session changed.");
        if (!profile) throw new Error("Profile not found");

        const authUser: AuthUser = {
          id: data.user.id,
          tenant_id: profile.tenant_id,
          email: profile.email,
          full_name: profile.full_name,
          role: profile.role as Role,
          is_active: profile.is_active,
        };
        setUser(authUser);
        return authUser;
      } catch (error) {
        if (current === operation) setUser(null);
        throw error;
      } finally {
        if (authController === controller) authController = null;
      }
    },
    changePassword: async (currentPassword, newPassword) => {
      if (!get().user?.is_active) throw new Error("Sign in to change your password.");
      if (authController) throw new Error("An account request is already in progress.");
      const { current, controller } = beginAuthRequest();
      try {
        const sb = getSupabase();
        if (!sb) throw new Error("Supabase client unavailable");

        // Re-authenticate with current password
        const { data, error: signInError } = await sb.auth.signInWithPassword({
          email: get().user!.email,
          password: currentPassword,
        });
        if (signInError) throw signInError;

        // Update password
        const { error: updateError } = await sb.auth.updateUser({
          password: newPassword,
        });
        if (updateError) throw updateError;

        if (current !== operation) throw new Error("Session changed.");

        get().expire("changed");
      } catch (error) {
        if (current !== operation || error instanceof Error && error.message === "Session changed.") throw error;
        const message = error instanceof Error ? error.message : "";
        // A lost reply can follow a committed change. Require re-login, never replay credentials.
        if (message.includes("401")) get().expire("session-ended");
        else get().expire("unconfirmed");
        throw error;
      } finally {
        if (authController === controller) authController = null;
      }
    },
    logout: async () => {
      const { controller } = beginAuthRequest();
      setUser(null);
      try {
        const sb = getSupabase();
        if (sb) await sb.auth.signOut();
      } catch {
        /* Local data is cleared even offline or when a new login supersedes logout. */
      } finally {
        if (authController === controller) authController = null;
      }
    },
    expire: (outcome) => {
      ++operation;
      bootstrapInFlight = null;
      authController?.abort();
      authController = null;
      setUser(null, outcome);
    },
  };
});

// Listen to Supabase auth changes
export function useSupabaseAuthListener() {
  const user = useAuth((s) => s.user);
  const sessionVersion = useAuth((s) => s.sessionVersion);
  const expire = useAuth((s) => s.expire);
  const bootstrap = useAuth((s) => s.bootstrap);

  useEffect(() => {
    const sb = createBrowserSupabaseClient();
    if (!sb) return;

    const { data: authSubscription } = sb.auth.onAuthStateChange((event, session) => {
      if (event === "SIGNED_OUT" || event === "TOKEN_REFRESHED") {
        expire();
        void bootstrap();
      }
    });

    return () => {
      authSubscription.subscription.unsubscribe();
    };
  }, [expire, bootstrap, user, sessionVersion]);
}