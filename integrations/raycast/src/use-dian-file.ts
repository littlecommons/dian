import { stat } from "node:fs/promises";
import { useCallback, useEffect, useRef, useState } from "react";
import { ageLabel } from "./day-rules";
import { isDianRunning, openDianQuietly } from "./dian";

/**
 * - `live`: dian is running. It writes only when something changes, so an old
 *   `generatedAt` is normal and nothing is said.
 * - `opening`: dian wasn't running; it's starting quietly to refresh the file.
 * - `stale`: it didn't refresh in time, or couldn't be opened.
 */
export type Freshness = "checking" | "live" | "opening" | "stale";

const refreshTimeout = 20_000;
const pollEvery = 1_500;

function explain(reason: unknown): string {
  const code = (reason as NodeJS.ErrnoException)?.code;
  if (code === "ENOENT")
    return "Open the TestFlight Mac app once so it can prepare this list.";
  if (code === "EPERM" || code === "EACCES")
    return "macOS is stopping Raycast from reading dian’s data. Allow it when asked, or give Raycast Full Disk Access in System Settings › Privacy & Security.";
  return reason instanceof Error ? reason.message : String(reason);
}

/** One of dian's local files, kept current while the command is open. */
export function useDianFile<T extends { generatedAt: string }>(
  path: string,
  read: () => Promise<T>,
) {
  const [data, setData] = useState<T>();
  const [error, setError] = useState<string>();
  const [freshness, setFreshness] = useState<Freshness>("checking");
  const [isReading, setIsReading] = useState(true);
  const generatedAt = useRef<string | undefined>(undefined);

  const refresh = useCallback(async () => {
    try {
      const next = await read();
      generatedAt.current = next.generatedAt;
      setData(next);
      setError(undefined);
    } catch (reason) {
      setError(explain(reason));
    } finally {
      setIsReading(false);
    }
  }, [read]);

  useEffect(() => {
    let isOpen = true;
    let modified: number | undefined;

    async function reread() {
      const latest = await stat(path).then(
        (info) => info.mtimeMs,
        () => undefined,
      );
      if (!isOpen || latest === modified) return;
      modified = latest;
      await refresh();
    }

    async function start() {
      await refresh();
      const before = generatedAt.current;
      try {
        if (await isDianRunning()) {
          if (isOpen) setFreshness("live");
          return;
        }
        if (!isOpen) return;
        setFreshness("opening");
        await openDianQuietly();
        const deadline = Date.now() + refreshTimeout;
        while (isOpen && Date.now() < deadline) {
          await new Promise((resolve) => setTimeout(resolve, 300));
          await reread();
          if (generatedAt.current !== before) {
            if (isOpen) setFreshness("live");
            return;
          }
        }
      } catch {
        // Not installed, or macOS refused: say the list is old.
      }
      if (isOpen) setFreshness("stale");
    }

    void start();
    // dian writes again as its own sync arrives, and after every action.
    const timer = setInterval(() => void reread(), pollEvery);
    return () => {
      isOpen = false;
      clearInterval(timer);
    };
  }, [path, refresh]);

  const isOld = freshness === "opening" || freshness === "stale";
  return {
    data,
    error,
    freshness,
    refresh,
    isLoading: isReading || freshness === "checking" || freshness === "opening",
    /** "as of 19 Dec", only when the list may be out of date. */
    asOf: data && isOld ? `as of ${ageLabel(data.generatedAt)}` : undefined,
  };
}
