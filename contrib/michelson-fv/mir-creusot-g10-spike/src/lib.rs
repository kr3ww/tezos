//! Grind batch **G10** — tickets: `TICKET`, `READ_TICKET`, `SPLIT_TICKET`,
//! `JOIN_TICKETS`.
//!
//! A ticket carries `(ticketer, content, amount)`. The security-critical property
//! is **amount conservation**: `SPLIT_TICKET` partitions the amount (`a + b ==
//! amount`, same ticketer/content), `JOIN_TICKETS` sums it, and a split→join
//! round-trip recovers the original amount. All operations are real (no `#[trusted]`)
//! and the conservation laws are proven.

use creusot_std::prelude::*;

pub struct Ticket {
    pub ticketer: i64,
    pub content: i64,
    pub amount: i64,
}

/// `TICKET`: mint `amount` units of `content` from `ticketer` (`None` if `amount == 0`).
#[requires(amount@ >= 0)]
#[ensures(match result {
    Some(t) => amount@ > 0
        && t.ticketer@ == ticketer@ && t.content@ == content@ && t.amount@ == amount@,
    None => amount@ == 0,
})]
pub fn ticket(ticketer: i64, content: i64, amount: i64) -> Option<Ticket> {
    if amount == 0 {
        None
    } else {
        Some(Ticket { ticketer, content, amount })
    }
}

/// `READ_TICKET`: expose `(ticketer, content, amount)` without consuming the ticket.
#[ensures(result.0@ == t.ticketer@ && result.1@ == t.content@ && result.2@ == t.amount@)]
pub fn read_ticket(t: &Ticket) -> (i64, i64, i64) {
    (t.ticketer, t.content, t.amount)
}

/// `SPLIT_TICKET`: split into amounts `a` and `b`; `Some` iff `a + b == amount`
/// (and both positive). Both halves keep the ticketer/content; **amount conserved**.
#[ensures(match result {
    Some((t1, t2)) =>
        a@ > 0 && b@ > 0 && a@ + b@ == t.amount@
        && t1.ticketer@ == t.ticketer@ && t1.content@ == t.content@ && t1.amount@ == a@
        && t2.ticketer@ == t.ticketer@ && t2.content@ == t.content@ && t2.amount@ == b@,
    None => a@ <= 0 || b@ <= 0 || a@ + b@ != t.amount@,
})]
pub fn split_ticket(t: &Ticket, a: i64, b: i64) -> Option<(Ticket, Ticket)> {
    if a > 0 && b > 0 && a.checked_add(b) == Some(t.amount) {
        Some((
            Ticket { ticketer: t.ticketer, content: t.content, amount: a },
            Ticket { ticketer: t.ticketer, content: t.content, amount: b },
        ))
    } else {
        None
    }
}

/// `JOIN_TICKETS`: join two tickets; `Some` iff same ticketer + content, with the
/// **amounts summed**.
#[requires(t1.amount@ >= 0 && t2.amount@ >= 0 && t1.amount@ + t2.amount@ <= i64::MAX@)]
#[ensures(match result {
    Some(t) =>
        t1.ticketer@ == t2.ticketer@ && t1.content@ == t2.content@
        && t.ticketer@ == t1.ticketer@ && t.content@ == t1.content@
        && t.amount@ == t1.amount@ + t2.amount@,
    None => t1.ticketer@ != t2.ticketer@ || t1.content@ != t2.content@,
})]
pub fn join_tickets(t1: &Ticket, t2: &Ticket) -> Option<Ticket> {
    if t1.ticketer == t2.ticketer && t1.content == t2.content {
        Some(Ticket {
            ticketer: t1.ticketer,
            content: t1.content,
            amount: t1.amount + t2.amount,
        })
    } else {
        None
    }
}

// --- conservation theorem ---------------------------------------------------

/// **Split then join recovers the original amount** (and ticketer/content), for any
/// valid split. The core no-inflation property of tickets.
#[requires(a@ > 0 && b@ > 0 && a@ + b@ == t.amount@ && a@ + b@ <= i64::MAX@)]
#[ensures(match result {
    Some(j) => j.amount@ == t.amount@ && j.ticketer@ == t.ticketer@ && j.content@ == t.content@,
    None => false,
})]
pub fn split_then_join(t: &Ticket, a: i64, b: i64) -> Option<Ticket> {
    match split_ticket(t, a, b) {
        Some((t1, t2)) => {
            proof_assert!(t1.amount@ + t2.amount@ == t.amount@);
            proof_assert!(t1.ticketer@ == t2.ticketer@ && t1.content@ == t2.content@);
            join_tickets(&t1, &t2)
        }
        None => None,
    }
}
