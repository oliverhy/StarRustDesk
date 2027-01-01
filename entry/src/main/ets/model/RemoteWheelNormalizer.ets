export interface RemoteWheelStep {
  x: number;
  y: number;
  limited: boolean;
  duplicate?: boolean;
}

class WheelRemainder {
  x: number = 0;
  y: number = 0;
  lastAt: number = -1;

  reset(): void {
    this.x = 0;
    this.y = 0;
    this.lastAt = -1;
  }
}

const AXIS_IDLE_MS = 250;
const MOUSE_NOTCH = 15;
const PAD_JITTER = 0.5;

function accumulateWheelAxis(remainder: number, delta: number, units: number, continuous: boolean, pad: boolean): number {
  // Sub-pixel wobble subtracts from the stroke instead of discarding it.
  // A real reversal must still respond immediately, without paying off inertia.
  const reverse = delta * remainder < 0 && (!pad || Math.abs(delta) > PAD_JITTER);
  const total: number = (reverse ? 0 : remainder) + delta;
  if (!continuous) return total;
  // 125 samples of 0.1 may sum to 12.499999999999972. Snap only rounding
  // noise at a continuous-axis boundary, not a short stroke or mouse notch.
  const boundary: number = Math.round(total / units) * units;
  return Math.abs(total - boundary) < 1e-9 ? boundary : total;
}

// RustDesk wheel packets contain detents, not pixels or platform axis units.
// Drop clipped whole steps rather than replaying them on the next tiny move.
export class RemoteWheelNormalizer {
  private primary: WheelRemainder = new WheelRemainder();
  private contacts: WheelRemainder = new WheelRemainder();
  private padOwner: string = '';
  private padSentAt: number = -1;
  private source: string = '';
  private device: number = -1;
  private padReportedAt: number = -1;
  private fineMouse: boolean = false;
  private lastAt: number = -1;
  private budgetAt: number = -1;
  private budget: number = 3;

  reset(): void {
    this.primary.reset();
    this.contacts.reset();
    this.padOwner = '';
    this.padSentAt = -1;
    this.source = '';
    this.device = -1;
    this.padReportedAt = -1;
    this.fineMouse = false;
    this.lastAt = -1;
    this.budgetAt = -1;
    this.budget = 3;
  }

  // Some pads lose their tool / device on END. Never replay its delta.
  // Only a continuous burst may carry a fraction into the next short swipe.
  finishAxis(ended: boolean, device: number): void {
    if (!ended || (this.source !== 'touchpad' && !this.fineMouse) ||
      (device >= 0 && this.device >= 0 && device !== this.device)) this.reset();
  }

  convert(x: number, y: number, source: string, device: number, now: number, scrollStep: number = 0): RemoteWheelStep {
    if (!Number.isFinite(x) || !Number.isFinite(y) || !Number.isFinite(now)) {
      this.reset();
      return { x: 0, y: 0, limited: true };
    }
    // A pad may report an axis and two contacts for the same gesture. Accumulate
    // them independently: a zero BEGIN or a tiny jitter must not claim the pad.
    const contact: boolean = source === 'touchpad-contact';
    const reportedPad = source === 'touchpad' || contact;
    if ((reportedPad || source === 'mouse') && x === 0 && y === 0) {
      return { x: 0, y: 0, limited: false };
    }
    // Finger gestures have explicit boundaries. A pause without lifting the
    // fingers is still the same stroke; axis-only devices need an idle timeout.
    const expired = now < this.lastAt || (source !== 'touch' && now - this.lastAt > AXIS_IDLE_MS);
    const different = device >= 0 && this.device >= 0 && device !== this.device;
    // An unlabelled high-resolution UPDATE can be part of the pad burst.
    // Never reclassify a whole mouse notch or an explicit mouse wheel step.
    const fine = source === 'mouse' && scrollStep === 0 && Math.max(Math.abs(x), Math.abs(y)) < MOUSE_NOTCH;
    const inferred = fine && !different && !expired && this.padReportedAt >= 0 &&
      now - this.padReportedAt <= AXIS_IDLE_MS;
    if (inferred) source = 'touchpad';
    const pad = reportedPad || inferred;
    const family: string = pad ? 'touchpad' : source;
    // The first UPDATE may be labelled mouse before the pad label arrives.
    // Recover only its unconsumed fraction, in pad units, on the same known device.
    if (source === 'touchpad' && this.fineMouse && !expired && device === this.device) {
      this.source = family;
    }
    if (expired || different || family !== this.source || (!pad && device !== this.device)) {
      this.reset();
      this.source = family;
    }
    if (device >= 0) this.device = device;
    if (reportedPad) this.padReportedAt = now;
    this.fineMouse = !pad && fine && device >= 0;
    if (pad && this.padOwner !== '' && source !== this.padOwner && now - this.padSentAt <= 120) {
      return { x: 0, y: 0, limited: false, duplicate: true };
    }
    this.lastAt = now;
    const remainder: WheelRemainder = contact ? this.contacts : this.primary;
    if (pad && now - remainder.lastAt > AXIS_IDLE_MS) remainder.reset();
    remainder.lastAt = now;
    if (this.budgetAt < 0 || now - this.budgetAt >= 32) {
      this.budgetAt = now;
      this.budget = 3;
    }
    // Keep remainders in input units. Dividing each mouse-labelled sample
    // first can turn 15 * (2 / 15) into just under two detents.
    const continuous = pad || source === 'touch' || fine;
    const units = pad ? 12.5 : source === 'touch' ? 12 : source === 'virtual' ? 1 : MOUSE_NOTCH;
    const totalX = accumulateWheelAxis(remainder.x, x, units, continuous, pad);
    const totalY = accumulateWheelAxis(remainder.y, y, units, continuous, pad);
    const wholeX: number = Math.trunc(totalX / units);
    const wholeY: number = Math.trunc(totalY / units);
    remainder.x = totalX - wholeX * units;
    remainder.y = totalY - wholeY * units;
    const maximum: number = Math.min(this.budget, source === 'mouse' || source === 'virtual' ? 1 : 3);
    const stepX: number = Math.max(-maximum, Math.min(maximum, wholeX));
    const stepY: number = Math.max(-maximum, Math.min(maximum, wholeY));
    this.budget -= Math.max(Math.abs(stepX), Math.abs(stepY));
    if (pad && (stepX !== 0 || stepY !== 0)) {
      this.padOwner = source;
      this.padSentAt = now;
      if (contact) this.primary.reset();
      else this.contacts.reset();
    }
    return { x: stepX === 0 ? 0 : stepX, y: stepY === 0 ? 0 : stepY,
      limited: stepX !== wholeX || stepY !== wholeY };
  }
}
