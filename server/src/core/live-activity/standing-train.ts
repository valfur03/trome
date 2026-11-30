import type { Departure } from "./station-departures";
import type { DirectionTrain } from "./line-directions";
import type { TransitLine } from "./station-catalog";

/**
 * The longest an RER train that PRIM says is at the platform stays shown past its expected time (`Departure.standingTrainLimitSeconds` of the app, which tells the reason).
 * Until then it stays as "At the platform", unless PRIM drops its entry or its flag; a metro train goes at its time, flag or not.
 */
export const standingTrainLimit = 60_000;

/** Whether the train stays shown past its time while PRIM says it is at the platform: RER trains only. */
export function isHeldAtThePlatform(departure: Departure): boolean {
  return departure.line.mode === "rer" && departure.isAtStop;
}

/** The moment when the Live Activity stops showing the train: its time, or, for a train held at the platform, its time plus the limit. */
export function leavesTheLiveActivityAt(departure: Departure): number {
  return isHeldAtThePlatform(departure) ? departure.time + standingTrainLimit : departure.time;
}

/**
 * The train as the Live Activity draws it at `now` from an answer that PRIM gave at `answeredAt` (`asDrawn` of the app, which tells the reason).
 * An RER train at the platform at its time, in an answer given before that time, counts as flagged once its time has passed: that answer could not flag it yet.
 */
export function asDrawn(departure: Departure, now: number, answeredAt: number): Departure {
  const { arrivalTime } = departure;
  if (departure.line.mode !== "rer" || departure.isAtStop || answeredAt >= departure.time || departure.time > now || arrivalTime === undefined || arrivalTime >= departure.time) {
    return departure;
  }
  return { ...departure, isAtStop: true };
}

/**
 * When a shown train leaves a page drawn at `now`: its time, or, for an RER train still on the page past its time at the platform (only a held train is), the end of its hold.
 * A shown train only knows its status, not PRIM's flag, so before its time it counts its time.
 */
export function leavesThePageAt(train: DirectionTrain, mode: TransitLine["mode"], now: number): number {
  return mode === "rer" && train.status === "atPlatform" && train.time <= now ? train.time + standingTrainLimit : train.time;
}
