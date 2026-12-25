// Dimensions here are always window-relative vp, including the visible part of a hinge.
export class Crease {
  left: number
  top: number
  width: number
  height: number

  constructor(left: number = 0, top: number = 0, width: number = 0, height: number = 0) {
    this.left = left
    this.top = top
    this.width = width
    this.height = height
  }
}

export class Panes {
  split: boolean
  rail: number
  list: number
  gap: number
  stacked: boolean

  constructor(split: boolean = false, rail: number = 0, list: number = 0,
    gap: number = 0, stacked: boolean = false) {
    this.split = split
    this.rail = rail
    this.list = list
    this.gap = gap
    this.stacked = stacked
  }
}

export function panes(width: number, height: number, folds: Crease[]): Panes {
  if (!Number.isFinite(width) || !Number.isFinite(height) || width <= 0 || height <= 0) return new Panes()
  for (const hinge of folds) {
    // Don't use a hinge outside a multi-window app or one that would leave an unusable pane.
    if (hinge.height > hinge.width && hinge.top < height && hinge.top + hinge.height > 0 &&
      hinge.left >= 264 && width - hinge.left - hinge.width >= 324) {
      const rail = hinge.left >= 526 ? 194 : 0
      return new Panes(true, rail, hinge.left - 4 - rail, hinge.width + 8)
    }
    if (hinge.width > hinge.height && hinge.left < width && hinge.left + hinge.width > 0 &&
      hinge.top >= 286 && height - hinge.top - hinge.height >= 324) {
      return new Panes(true, 0, hinge.top - 4, hinge.height + 8, true)
    }
  }
  if (width < 600) return new Panes()
  const rail = width >= 1080 ? 196 : 0
  const list = Math.min(420, Math.max(272, Math.round((width - rail) * 0.38)))
  return new Panes(true, rail, list, 1)
}
