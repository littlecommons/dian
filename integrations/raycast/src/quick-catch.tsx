import {
  Action,
  ActionPanel,
  Form,
  Icon,
  showHUD,
  showToast,
  Toast,
} from "@raycast/api";
import { useMemo, useState } from "react";
import { localDayKey } from "./day-rules";
import { dianURL, sendCapture } from "./dian";

type Placement = "inbox" | "today" | "tomorrow" | "day" | "week" | "month";
type TimeChoice =
  | "none"
  | "in30"
  | "in60"
  | "09:00"
  | "12:00"
  | "17:00"
  | "21:00"
  | "custom";

type FormValues = {
  title: string;
  kind: "task" | "event" | "note";
  detail?: string;
  date?: Date;
  customTime?: string;
  duration: string;
};

export default function Command() {
  const [placement, setPlacement] = useState<Placement>("inbox");
  const [timeChoice, setTimeChoice] = useState<TimeChoice>("none");
  const [isSubmitting, setIsSubmitting] = useState(false);
  const isDay =
    placement === "today" || placement === "tomorrow" || placement === "day";
  const asksForDate =
    placement === "day" || placement === "week" || placement === "month";
  const defaultDate = useMemo(() => new Date(), []);

  async function submit(values: FormValues) {
    const title = values.title.trim();
    if (!title) {
      await showToast({
        style: Toast.Style.Failure,
        title: "Write something first",
      });
      return;
    }

    let scope: "inbox" | "day" | "week" | "month" = "inbox";
    let date: Date | undefined;
    if (placement === "today") {
      scope = "day";
      date = new Date();
    } else if (placement === "tomorrow") {
      scope = "day";
      date = new Date();
      date.setDate(date.getDate() + 1);
    } else if (placement !== "inbox") {
      scope = placement;
      date = values.date;
    }

    if (scope !== "inbox" && !date) {
      await showToast({ style: Toast.Style.Failure, title: "Choose a date" });
      return;
    }

    let time: string | undefined;
    if (scope === "day") {
      if (timeChoice === "in30" || timeChoice === "in60") {
        const resolved = new Date();
        resolved.setMinutes(
          resolved.getMinutes() + (timeChoice === "in30" ? 30 : 60),
        );
        date = resolved;
        time = `${String(resolved.getHours()).padStart(2, "0")}:${String(resolved.getMinutes()).padStart(2, "0")}`;
      } else if (timeChoice === "custom") {
        const candidate = values.customTime?.trim();
        if (!candidate || !/^([01]\d|2[0-3]):[0-5]\d$/.test(candidate)) {
          await showToast({
            style: Toast.Style.Failure,
            title: "Use a 24-hour time like 14:30",
          });
          return;
        }
        time = candidate;
      } else if (timeChoice !== "none") {
        time = timeChoice;
      }
    }

    setIsSubmitting(true);
    try {
      await sendCapture({
        id: crypto.randomUUID(),
        title,
        kind: values.kind,
        detail: values.detail?.trim(),
        scope,
        date: date ? localDayKey(date) : undefined,
        time,
        duration: time ? values.duration : undefined,
      });
      await showHUD(scope === "inbox" ? "Caught in dian" : "Filed in dian");
    } catch (error) {
      await showToast({
        style: Toast.Style.Failure,
        title: "Couldn’t reach dian",
        message: error instanceof Error ? error.message : String(error),
      });
      setIsSubmitting(false);
    }
  }

  async function recordVoice() {
    try {
      await new Promise<void>((resolve, reject) => {
        import("node:child_process").then(({ execFile }) => {
          execFile(
            "/usr/bin/open",
            [dianURL("quick-catch", { record: "1" })],
            (error) => (error ? reject(error) : resolve()),
          );
        });
      });
    } catch (error) {
      await showToast({
        style: Toast.Style.Failure,
        title: "Couldn’t open dian’s recorder",
        message: error instanceof Error ? error.message : String(error),
      });
    }
  }

  return (
    <Form
      isLoading={isSubmitting}
      navigationTitle="Quick Catch"
      actions={
        <ActionPanel>
          <Action.SubmitForm
            title="File in Dian"
            icon={Icon.CheckCircle}
            onSubmit={submit}
          />
          <Action
            title="Record Voice Catch in Dian"
            icon={Icon.Microphone}
            shortcut={{ modifiers: ["cmd", "shift"], key: "r" }}
            onAction={recordVoice}
          />
        </ActionPanel>
      }
    >
      <Form.TextField
        id="title"
        title="Catch"
        placeholder="What needs catching?"
        autoFocus
      />
      <Form.Dropdown id="kind" title="Type" defaultValue="task">
        <Form.Dropdown.Item value="task" title="Task" icon={Icon.Circle} />
        <Form.Dropdown.Item
          value="event"
          title="Event"
          icon={Icon.CircleProgress}
        />
        <Form.Dropdown.Item value="note" title="Note" icon={Icon.Minus} />
      </Form.Dropdown>
      <Form.TextArea id="detail" title="Description" placeholder="Optional" />

      <Form.Separator />
      <Form.Dropdown
        id="placement"
        title="Place"
        value={placement}
        onChange={(value) => setPlacement(value as Placement)}
      >
        <Form.Dropdown.Item
          value="inbox"
          title="Caught pile"
          icon={Icon.Tray}
        />
        <Form.Dropdown.Item value="today" title="Today" icon={Icon.Sun} />
        <Form.Dropdown.Item
          value="tomorrow"
          title="Tomorrow"
          icon={Icon.ArrowRight}
        />
        <Form.Dropdown.Item
          value="day"
          title="Choose a day…"
          icon={Icon.Calendar}
        />
        <Form.Dropdown.Item
          value="week"
          title="Choose a week…"
          icon={Icon.Calendar}
        />
        <Form.Dropdown.Item
          value="month"
          title="Choose a month…"
          icon={Icon.Calendar}
        />
      </Form.Dropdown>

      {asksForDate ? (
        <Form.DatePicker
          id="date"
          title="Date"
          type={Form.DatePicker.Type.Date}
          defaultValue={defaultDate}
        />
      ) : null}

      {isDay ? (
        <Form.Dropdown
          id="timeChoice"
          title="Time"
          value={timeChoice}
          onChange={(value) => setTimeChoice(value as TimeChoice)}
        >
          <Form.Dropdown.Item value="none" title="No time" />
          {placement === "today" ? (
            <Form.Dropdown.Item value="in30" title="In 30 minutes" />
          ) : null}
          {placement === "today" ? (
            <Form.Dropdown.Item value="in60" title="In 1 hour" />
          ) : null}
          <Form.Dropdown.Item value="09:00" title="9:00 AM" />
          <Form.Dropdown.Item value="12:00" title="12:00 PM" />
          <Form.Dropdown.Item value="17:00" title="5:00 PM" />
          <Form.Dropdown.Item value="21:00" title="9:00 PM" />
          <Form.Dropdown.Item value="custom" title="Write a time…" />
        </Form.Dropdown>
      ) : null}

      {isDay && timeChoice === "custom" ? (
        <Form.TextField
          id="customTime"
          title="Starts"
          placeholder="14:30"
          info="24-hour time"
        />
      ) : null}

      {isDay && timeChoice !== "none" ? (
        <Form.Dropdown id="duration" title="Lasts" defaultValue="60">
          <Form.Dropdown.Item value="5" title="5 minutes" />
          <Form.Dropdown.Item value="15" title="15 minutes" />
          <Form.Dropdown.Item value="30" title="30 minutes" />
          <Form.Dropdown.Item value="60" title="1 hour" />
          <Form.Dropdown.Item value="120" title="2 hours" />
        </Form.Dropdown>
      ) : null}
    </Form>
  );
}
