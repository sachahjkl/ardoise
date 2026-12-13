# Sidebar

Rex owns session order. A drop names the next session, so a concurrent insertion cannot change the destination index.
Pins form a local group above the other sessions on each computer. A drop into another group adopts that group's pin state.
Detaching hides a row and its children only in the local projection. A session window owns all its tabs except
those already in separate windows. Its identity uses the host and session, never the active tab. Keep each
pane subscribed even when the main window shows another host or no session. Closing restores Rex order and
the local pin. Dropping on a session selects a neighbour. The host heading accepts a return even for an empty list.
Computer order, colors, folds, pins and visibility belong to the window's local state. Use stable computer and Rex IDs,
never addresses or translated labels. Store width in em so it follows the interface font.
Resolve the visible width once per frame. The first tab and the resize handle share the same vertical stroke.
When the sidebar closes, the terminal and the strip both start at zero. Keep controls out of that alignment.
The search field and session actions share the first row with the terminal tabs. Keep them outside the
draggable caption so a text selection cannot move the window. In full screen, keep them above the list.
The first computer row supplies the space below search. Reserve top padding only above the full-screen search field.
The sidebar, resize handle and caption form one surface. Only the selected tab uses the terminal background.

The session is the selection unit. Keep it highlighted when its tabs are visible. Computers are group headings
and return targets. Keep the heading visible even after the last session leaves the window.
Show the number of attached terminals until the pointer or keyboard enters the row. Then offer the row actions.
Rex can list a session before it sends its terminals. Omit an unknown count rather than reporting zero.
Keep the same row pitch for headings, sessions and terminals so scrolling can skip offscreen rows.

Sessions start closed. Save explicit expansions by computer and Rex session ID. A computer or session match
respects that choice. A terminal-only match temporarily opens its session and shows just the matching terminals.
Clearing the filter restores the folds. Closing a forced result clears the filter so the row can stay closed.
Only sidebar focus reserves the rename key. Shells keep their function keys elsewhere.
