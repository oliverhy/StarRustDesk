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

function accumulateWheelAxis(remainder: number, delta: number, units: number, divisor: number): number {
  const total: number = (delta * remainder < 0 ? 0 : remainder) + delta / divisor;
  if (units === 1) return total;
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
    this.lastAt = -1;
    this.budgetAt = -1;
    this.budget = 3;
  }

  convert(x: number, y: number, source: string, device: number, now: number): RemoteWheelStep {
    if (!Number.isFinite(x) || !Number.isFinite(y) || !Number.isFinite(now)) {
      this.reset();
      return { x: 0, y: 0, limited: true };
    }
    // A pad may report an axis and two contacts for the same gesture. Accumulate
    // them independently: a zero BEGIN or a tiny jitter must not claim the pad.
    const contact: boolean = source === 'touchpad-contact';
    const pad: boolean = source === 'touchpad' || contact;
    if (pad && x === 0 && y === 0) return { x: 0, y: 0, limited: false };
    const family: string = pad ? 'touchpad' : source;
    // Finger gestures have explicit boundaries. A pause without lifting the
    // fingers is still the same stroke; axis-only devices need an idle timeout.
    const expired: boolean = source !== 'touch' && now - this.lastAt > 250;
    if (family !== this.source || device !== this.device || now < this.lastAt || expired) {
      this.reset();
      this.source = family;
      this.device = device;
    }
    if (pad && this.padOwner !== '' && source !== this.padOwner && now - this.padSentAt <= 120) {
      return { x: 0, y: 0, limited: false, duplicate: true };
    }
    this.lastAt = now;
    const remainder: WheelRemainder = contact ? this.contacts : this.primary;
    if (pad && now - remainder.lastAt > 250) remainder.reset();
    remainder.lastAt = now;
    if (this.budgetAt < 0 || now - this.budgetAt >= 32) {
      this.budgetAt = now;
      this.budget = 3;
    }
    // Sum continuous movement before dividing: six 2-vp samples must count
    // exactly like one 12-vp sample. Keep discrete wheel angle conversion intact.
    const continuous: boolean = pad || source === 'touch';
    const units: number = pad ? 12.5 : source === 'touch' ? 12 : 1;
    const divisor: number = continuous || source === 'virtual' ? 1 : 15;
    const totalX: number = accumulateWheelAxis(remainder.x, x, units, divisor);
    const totalY: number = accumulateWheelAxis(remainder.y, y, units, divisor);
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
