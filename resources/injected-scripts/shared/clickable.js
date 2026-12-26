// What on a page can be clicked or typed into. Shared by hint navigation, which labels such elements,
// and the automation script, which lists them for a program — each in its own isolated world, with
// this file put in front of its script.
var __dsClickable = globalThis.__dsClickable || (function () {
  var CLICK_ROLES = { button: 1, link: 1, checkbox: 1, radio: 1, menuitem: 1,
    menuitemcheckbox: 1, menuitemradio: 1, tab: 1, switch: 1, option: 1 };

  // The root of an editable region: contentEditable set HERE, not merely inherited from an
  // ancestor. contentEditable is inherited, so every node inside an editor reports editable;
  // the host is the one whose parent isn't. Lets us treat the editor itself as one surface
  // (hint it, focus it) while interactive controls inside it (links, buttons) are handled on
  // their own terms.
  function isEditableHost(el) {
    return el.isContentEditable && (!el.parentElement || !el.parentElement.isContentEditable);
  }

  // The rule that makes `el` clickable, as a short name, or "" if it isn't. Returning the reason
  // (rather than a bool) lets hint navigation's DEBUG_EXPLAIN trace attribute each hint to a
  // single rule with no parallel copy of this logic to drift.
  function reason(el, cs) {
    if (el.disabled) return "";
    if (cs.visibility === "hidden" || cs.display === "none" || parseFloat(cs.opacity) === 0) return "";
    var tag = el.tagName;
    if (tag === "A") return el.hasAttribute("href") ? "a[href]" : "";
    if (tag === "BUTTON" || tag === "SELECT" || tag === "TEXTAREA" || tag === "SUMMARY") return tag.toLowerCase();
    if (tag === "INPUT") return (el.getAttribute("type") || "").toLowerCase() !== "hidden" ? "input" : "";
    // contentEditable is inherited, so every element inside an editor (a ProseMirror/TipTap
    // tree of ul/li/p/div wrappers) reports editable and would each be hinted. Credit only the
    // editing host — one hint to focus the editor, not one per node. A non-host editable node
    // is content, so fall through: an interactive control inside the editor (an <a>, a
    // role=button) still matches its own rule below, and a real <input> matched earlier.
    if (isEditableHost(el)) return "contenteditable";
    if (el.hasAttribute("onclick")) return "onclick";
    if (el.hasAttribute("jsaction")) return "jsaction";
    if (el.hasAttribute("tabindex")) return "tabindex";
    var role = el.getAttribute("role");
    if (role && CLICK_ROLES[role]) return "role:" + role;
    // cursor:pointer catches divs wired up via addEventListener (no inline handler to
    // detect). It's inherited, so a pointer <div> reports pointer on every descendant;
    // only credit the element that ORIGINATES it (its parent isn't pointer), so a
    // clickable card isn't hinted once per child.
    if (cs.cursor === "pointer") {
      var p = el.parentElement;
      if (!p || getComputedStyle(p).cursor !== "pointer") return "cursor:pointer";
    }
    return "";
  }

  return { isEditableHost: isEditableHost, reason: reason };
})();
