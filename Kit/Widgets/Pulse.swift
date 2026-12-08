//
//  Pulse.swift
//  Kit
//
//  Compact multi-value menu bar widget: a row of small "caption over value"
//  cells (for example CPU 37% · MEM 62% · AG 5). Each cell carries a level
//  (normal, warning, critical) that only changes the value colour, so the
//  widget stays quiet until something needs attention.
//

import Cocoa

public enum PulseLevel: Int, Codable {
    case normal = 0
    case warning = 1
    case critical = 2
    
    public var color: NSColor {
        switch self {
        case .normal: return .textColor
        case .warning: return .systemOrange
        case .critical: return .systemRed
        }
    }
}

public struct PulseCell: Equatable {
    public var caption: String
    public var value: String
    public var level: PulseLevel
    
    public init(caption: String, value: String, level: PulseLevel = .normal) {
        self.caption = caption
        self.value = value
        self.level = level
    }
}

public class PulseWidget: WidgetWrapper {
    private var cells: [PulseCell] = []
    
    private let captionSize: CGFloat = 7
    private let valueSize: CGFloat = 12
    private let cellSpacing: CGFloat = 6
    
    public init(title: String, preview: Bool = false) {
        super.init(.pulse, title: title, frame: CGRect(
            x: 0,
            y: Constants.Widget.margin.y,
            width: 80 + (2*Constants.Widget.margin.x),
            height: Constants.Widget.height - (2*Constants.Widget.margin.y)
        ))
        
        if preview {
            self.cells = [
                PulseCell(caption: "CPU", value: "37%"),
                PulseCell(caption: "MEM", value: "62%"),
                PulseCell(caption: "AG", value: "5")
            ]
        }
        
        self.canDrawConcurrently = true
    }
    
    required public init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        
        let cells: [PulseCell] = self.queue.sync { self.cells }
        if cells.isEmpty {
            self.setWidth(0)
            return
        }
        
        let captionStyle = NSMutableParagraphStyle()
        captionStyle.alignment = .left
        let captionAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: self.captionSize, weight: .medium),
            .foregroundColor: (self.isDarkMode ? NSColor.white : NSColor.textColor).withAlphaComponent(0.7),
            .paragraphStyle: captionStyle
        ]
        let valueFont = NSFont.monospacedDigitSystemFont(ofSize: self.valueSize, weight: .regular)
        
        var x: CGFloat = Constants.Widget.margin.x
        for (i, cell) in cells.enumerated() {
            let valueAttributes: [NSAttributedString.Key: Any] = [
                .font: cell.level == .normal ? valueFont : NSFont.monospacedDigitSystemFont(ofSize: self.valueSize, weight: .semibold),
                .foregroundColor: cell.level == .normal ? (self.isDarkMode ? NSColor.white : NSColor.textColor) : cell.level.color
            ]
            let caption = NSAttributedString(string: cell.caption, attributes: captionAttributes)
            let value = NSAttributedString(string: cell.value, attributes: valueAttributes)
            // reserve room for two digits so the item does not jitter between 9% and 10%
            let template = NSAttributedString(string: "00%", attributes: valueAttributes)
            let width = ceil(max(caption.size().width, value.size().width, cell.value.hasSuffix("%") ? template.size().width : 0))
            
            caption.draw(with: CGRect(x: x, y: 12, width: width, height: self.captionSize))
            value.draw(with: CGRect(x: x, y: 1, width: width, height: self.valueSize + 1))
            
            x += width
            if i < cells.count - 1 {
                x += self.cellSpacing
            }
        }
        x += Constants.Widget.margin.x
        
        self.setWidth(ceil(x))
    }
    
    public func setCells(_ newCells: [PulseCell]) {
        let updated = self.queue.sync { () -> Bool in
            guard self.cells != newCells else { return false }
            self.cells = newCells
            return true
        }
        guard updated else { return }
        DispatchQueue.main.async(execute: {
            self.needsDisplay = true
        })
    }
}
