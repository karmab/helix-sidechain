#!/usr/bin/osascript

-- Sets the Side Chain of the open "Helix Stadium Native" plug-in window in
-- Logic Pro to Input > Input 3.
--
-- Usage:   osascript ~/helix-sidechain.applescript
--
-- Notes:
--   * The Helix Stadium Native plug-in window must be open.
--   * Logic only exposes its windows to AppleScript while it is frontmost,
--     so the script activates Logic first (focus switches for ~2 seconds).
--   * Always re-applies (never trusts the displayed value): after a
--     performance/patch change Logic can leave the pop-up DISPLAYING
--     "Input 3" while the side chain is actually reset to None.
--   * The terminal app running this needs Accessibility permission
--     (System Settings > Privacy & Security > Accessibility).

on run
	tell application "Logic Pro" to activate
	delay 1
	tell application "System Events"
		tell process "Logic Pro"
			-- Wait until Logic is actually frontmost (windows are only
			-- visible to AppleScript while it is)
			set fmOK to false
			repeat 10 times
				try
					if frontmost then
						set fmOK to true
						exit repeat
					end if
				end try
				delay 0.5
			end repeat
			if not fmOK then error "Logic Pro did not come to the front"
			
			-- Find the window that shows the Helix Stadium Native plug-in
			set theBtn to missing value
			set attempts to 0
			repeat until theBtn is not missing value
				set attempts to attempts + 1
				if attempts > 10 then exit repeat
				set winList to every window
				repeat with w in winList
					try
						set wn to name of w
						if wn does not contain ".logicx" then
							set ec to entire contents of w
							set hasPlugin to false
							repeat with e in ec
								try
									if role of e is "AXStaticText" and value of e is "Helix Stadium Native" then set hasPlugin to true
								end try
							end repeat
							if hasPlugin then
								repeat with e in ec
									try
										if role of e is "AXPopUpButton" then
											set hh to ""
											try
												set hh to help of e
											end try
											if hh contains "Side Chain" then set theBtn to contents of e
										end if
									end try
								end repeat
								exit repeat
							end if
						end if
					end try
				end repeat
				if theBtn is missing value then delay 0.5
			end repeat
			if theBtn is missing value then error "Could not find the Helix Stadium Native plug-in window - is it open?"
			
			set beforeVal to value of theBtn
			
			-- Open the Side Chain menu and pick Input > Input 3
			click theBtn
			delay 0.5
			try
				click (menu item "Input" of menu 1 of theBtn)
				delay 0.4
				click (menu item "Input 3" of menu 1 of menu item "Input" of menu 1 of theBtn)
			on error errMsg
				try
					key code 53 -- close any menu left open
				end try
				error "Could not pick Input/Input 3 from the Side Chain menu: " & errMsg
			end try
			
			-- Verify the result by reading the control back
			delay 0.5
			set afterVal to value of theBtn
			if afterVal contains "Input 3" then
				return "SUCCESS - side chain set from '" & beforeVal & "' to '" & afterVal & "'"
			else
				return "VALIDATION FAILED - clicked the menu item but Side Chain reads '" & afterVal & "' (was '" & beforeVal & "')"
			end if
		end tell
	end tell
end run
