import { openDestination } from "./shared-actions";

export default async function Command() {
  await openDestination("today");
}
