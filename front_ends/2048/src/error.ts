import { writable } from "svelte/store";

export function isBalanceTooLowError(err: unknown): boolean {
    // We'll normalize to string and just scan for the well-known id.
    // Example err.message we saw:
    // [move(left)] Http error response: (500) [{"kind":"temporary","id":"proto.023-PtSeouLo.contract.balance_too_low",...}]
    let msg: string | undefined;

    if (typeof err === "string") {
        msg = err;
    } else if (err instanceof Error) {
        msg = err.message;
    } else if (err && typeof err === "object") {
        try {
            msg = JSON.stringify(err);
        } catch {
            // swallow
        }
    }

    if (!msg) return false;

    return msg.includes("contract.balance_too_low");
}

export type LoggedError = { time: string; message: string };

export const errors = writable<LoggedError[]>([]);

export function logError(err: unknown, context?: string) {
    const now = new Date();
    const hh = String(now.getHours()).padStart(2, "0");
    const mm = String(now.getMinutes()).padStart(2, "0");
    const ss = String(now.getSeconds()).padStart(2, "0");

    let msg: string;

    if (typeof err === "string") {
        msg = err;
    } else if (err instanceof Error) {
        msg = err.message || err.toString();
    } else if (err && typeof err === "object") {
        try {
            msg = JSON.stringify(err);
        } catch {
            msg = String(err);
        }
    } else {
        msg = String(err);
    }

    if (context) {
        msg = `[${context}] ${msg}`;
    }

    console.error("AppError:", msg, err);

    errors.update((_list) => [
        {
            time: `${hh}:${mm}:${ss}`,
            message: msg,
        },
    ]);
}

