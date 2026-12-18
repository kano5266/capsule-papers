import SwiftUI

package struct Flow: Layout {
  package var spacing: CGFloat = 6
  package var centered = false   /* as a paper's first page sets its authors */
  package func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let width = proposal.width ?? .infinity
    var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
    for s in subviews {
      let size = s.sizeThatFits(.unspecified)
      if x > 0 && x + size.width > width { x = 0; y += line + spacing; line = 0 }
      x += size.width + spacing; line = max(line, size.height); widest = max(widest, x - spacing)
    }
    return CGSize(width: min(widest, width), height: y + line)
  }
  package func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    var lines: [(views: [(LayoutSubview, CGSize)], width: CGFloat, height: CGFloat)] = [([], 0, 0)]
    for s in subviews {
      let size = s.sizeThatFits(.unspecified)
      if !lines[lines.count - 1].views.isEmpty && lines[lines.count - 1].width + spacing + size.width > bounds.width { lines.append(([], 0, 0)) }
      let i = lines.count - 1
      lines[i].width += (lines[i].views.isEmpty ? 0 : spacing) + size.width
      lines[i].height = max(lines[i].height, size.height)
      lines[i].views.append((s, size))
    }
    var y = bounds.minY
    for l in lines {
      var x = bounds.minX + (centered ? (bounds.width - l.width) / 2 : 0)
      for (s, size) in l.views { s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size)); x += size.width + spacing }
      y += l.height + spacing
    }
  }
  package init(spacing: CGFloat = 6, centered: Bool = false) { self.spacing = spacing; self.centered = centered }
}
