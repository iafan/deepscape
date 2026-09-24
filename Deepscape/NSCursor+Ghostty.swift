//
//  NSCursor+Ghostty.swift
//  Deepscape
//
//  Maps Ghostty's requested mouse shapes onto AppKit cursors.
//

import Cocoa
import GhosttyKit

extension NSCursor {
    /// The AppKit cursor for a shape libghostty requests via `GHOSTTY_ACTION_MOUSE_SHAPE`
    /// (the pointing hand over a Cmd-hovered link, the I-beam over text, or whatever a
    /// TUI asks for with OSC 22). Nil for shapes with no AppKit equivalent, which callers
    /// ignore so the current cursor stays — mirrors Ghostty.app's `setCursorShape`.
    static func ghostty(_ shape: ghostty_action_mouse_shape_e) -> NSCursor? {
        switch shape {
        case GHOSTTY_MOUSE_SHAPE_DEFAULT:       return .arrow
        case GHOSTTY_MOUSE_SHAPE_TEXT:          return .iBeam
        case GHOSTTY_MOUSE_SHAPE_VERTICAL_TEXT: return .iBeamCursorForVerticalLayout
        case GHOSTTY_MOUSE_SHAPE_POINTER:       return .pointingHand
        case GHOSTTY_MOUSE_SHAPE_GRAB:          return .openHand
        case GHOSTTY_MOUSE_SHAPE_GRABBING:      return .closedHand
        case GHOSTTY_MOUSE_SHAPE_CROSSHAIR:     return .crosshair
        case GHOSTTY_MOUSE_SHAPE_CONTEXT_MENU:  return .contextualMenu
        case GHOSTTY_MOUSE_SHAPE_NOT_ALLOWED,
             GHOSTTY_MOUSE_SHAPE_NO_DROP:       return .operationNotAllowed
        case GHOSTTY_MOUSE_SHAPE_COPY:          return .dragCopy
        case GHOSTTY_MOUSE_SHAPE_ALIAS:         return .dragLink
        case GHOSTTY_MOUSE_SHAPE_ZOOM_IN:       return .zoomIn
        case GHOSTTY_MOUSE_SHAPE_ZOOM_OUT:      return .zoomOut
        case GHOSTTY_MOUSE_SHAPE_COL_RESIZE:    return .columnResize
        case GHOSTTY_MOUSE_SHAPE_ROW_RESIZE:    return .rowResize
        case GHOSTTY_MOUSE_SHAPE_EW_RESIZE:     return .columnResize(directions: .all)
        case GHOSTTY_MOUSE_SHAPE_NS_RESIZE:     return .rowResize(directions: .all)
        case GHOSTTY_MOUSE_SHAPE_N_RESIZE:      return .frameResize(position: .top, directions: .all)
        case GHOSTTY_MOUSE_SHAPE_S_RESIZE:      return .frameResize(position: .bottom, directions: .all)
        case GHOSTTY_MOUSE_SHAPE_E_RESIZE:      return .frameResize(position: .right, directions: .all)
        case GHOSTTY_MOUSE_SHAPE_W_RESIZE:      return .frameResize(position: .left, directions: .all)
        case GHOSTTY_MOUSE_SHAPE_NE_RESIZE:     return .frameResize(position: .topRight, directions: .all)
        case GHOSTTY_MOUSE_SHAPE_NW_RESIZE:     return .frameResize(position: .topLeft, directions: .all)
        case GHOSTTY_MOUSE_SHAPE_SE_RESIZE:     return .frameResize(position: .bottomRight, directions: .all)
        case GHOSTTY_MOUSE_SHAPE_SW_RESIZE:     return .frameResize(position: .bottomLeft, directions: .all)
        case GHOSTTY_MOUSE_SHAPE_NESW_RESIZE:   return .frameResize(position: .topRight, directions: .all)
        case GHOSTTY_MOUSE_SHAPE_NWSE_RESIZE:   return .frameResize(position: .topLeft, directions: .all)
        default:                                return nil
        }
    }
}
