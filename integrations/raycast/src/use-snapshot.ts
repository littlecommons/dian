import { DianSnapshot, readSnapshot, snapshotPath } from "./dian";
import { useDianFile } from "./use-dian-file";

export function useSnapshot() {
  const { data, ...rest } = useDianFile<DianSnapshot>(
    snapshotPath,
    readSnapshot,
  );
  return { snapshot: data, ...rest };
}
