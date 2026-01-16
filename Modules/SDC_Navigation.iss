objectdef sdc_navigation
{
    variable string LastAction = ""
    variable int64 LastDestinationID = -1
    variable int64 LastFollowingTargetID = 0
    variable bool WasWarping = FALSE
    
    ; Configurable keep-at-range distance (in meters)
    variable int KeepAtRangeDistance = 1000
    
    method Initialize()
    {
        This.LastAction:Set[""]
        This.LastDestinationID:Set[-1]
        This.LastFollowingTargetID:Set[0]
        This.WasWarping:Set[FALSE]
        echo "SDC Navigation: Initialized with KeepAtRange distance: ${This.KeepAtRangeDistance}m"
    }
    
    ; Set the keep-at-range distance
    method SetKeepAtRangeDistance(int distance)
    {
        This.KeepAtRangeDistance:Set[${distance}]
        echo "SDC Navigation: KeepAtRange distance set to ${distance}m"
    }
    
    ; ===== DESTINATION HANDLER =====
    ; Use Universe[systemID]:SetDestination for SOLAR SYSTEMS
    method SetDestination(int destinationSystemID)
    {
        ; Don't process the same destination again
        if ${destinationSystemID} == ${This.LastDestinationID}
            return
        
        This.LastDestinationID:Set[${destinationSystemID}]
        
        if ${destinationSystemID} > 0
        {
            echo "SDC Navigation: ============================================"
            echo "SDC Navigation: SETTING DESTINATION to System ID ${destinationSystemID}"

            ; Use Universe TLO to get the solar system and set destination
            if ${Universe[${destinationSystemID}](exists)}
            {
                echo "SDC Navigation: Universe[${destinationSystemID}] exists - Name: ${Universe[${destinationSystemID}].Name}"
                Universe[${destinationSystemID}]:SetDestination
                echo "SDC Navigation: Destination set via Universe:SetDestination"
            }
            else
            {
                echo "SDC Navigation: ERROR - Universe[${destinationSystemID}] does not exist!"
                ; Fallback: try EVE:AddWaypoint
                echo "SDC Navigation: Trying fallback EVE:AddWaypoint[${destinationSystemID}]"
                EVE:AddWaypoint[${destinationSystemID}]
            }

            echo "SDC Navigation: ============================================"
        }
        else
        {
            echo "SDC Navigation: Destination cleared"
            EVE:ClearAllWaypoints
        }
    }

    ; Set destination via STATION ID - uses EVE:AddWaypoint which works for stations
    ; NOTE: EVE.Station[id] TLO is UNRELIABLE per wiki docs - often returns NULL for valid IDs
    ; The correct approach is EVE:AddWaypoint[stationID] which sets stations as destinations
    ; Station IDs are typically in the 60,000,000+ range
    method SetDestinationStation(int64 stationID)
    {
        ; Don't process the same destination again
        if ${stationID} == ${This.LastDestinationID}
            return

        This.LastDestinationID:Set[${stationID}]

        if ${stationID} > 0
        {
            echo "SDC Navigation: ============================================"
            echo "SDC Navigation: SETTING DESTINATION to Station ID ${stationID}"

            ; Clear existing waypoints and set station as destination
            ; EVE:AddWaypoint works for stations, systems, and bookmarks per ISXEVE changelog:
            ; "SetDestination and AddWaypoint both now will set destination to the target item (Station, etc)"
            EVE:ClearAllWaypoints
            EVE:AddWaypoint[${stationID}]
            echo "SDC Navigation: Destination set via EVE:AddWaypoint[${stationID}]"

            ; Log station name if available (EVE.Station TLO is unreliable but may work for display)
            if ${EVE.Station[${stationID}](exists)}
            {
                echo "SDC Navigation: Station Name: ${EVE.Station[${stationID}].Name}"
            }

            echo "SDC Navigation: ============================================"
        }
    }

    ; Smart destination setter - detects ID type and routes to correct method
    ; Station IDs: 60,000,000+ range
    ; System IDs: 30,000,000 range
    method SetDestinationAuto(int64 destinationID)
    {
        ; Don't process the same destination again
        if ${destinationID} == ${This.LastDestinationID}
            return

        if ${destinationID} <= 0
        {
            echo "SDC Navigation: Clearing destination"
            EVE:ClearAllWaypoints
            return
        }

        echo "SDC Navigation: Auto-detecting destination type for ID ${destinationID}"

        ; Check if it's a station (60M+ range typically)
        if ${destinationID} > 60000000
        {
            echo "SDC Navigation: ID appears to be a Station ID (>60M)"
            This:SetDestinationStation[${destinationID}]
        }
        elseif ${destinationID} > 30000000 && ${destinationID} < 40000000
        {
            echo "SDC Navigation: ID appears to be a Solar System ID (30M-40M range)"
            This:SetDestination[${destinationID}]
        }
        else
        {
            ; Unknown range - try station first, then system
            echo "SDC Navigation: Unknown ID range - trying station first"
            if ${EVE.Station[${destinationID}](exists)}
            {
                This:SetDestinationStation[${destinationID}]
            }
            elseif ${Universe[${destinationID}](exists)}
            {
                This:SetDestination[${destinationID}]
            }
            else
            {
                echo "SDC Navigation: ERROR - Could not resolve destination ID ${destinationID}"
            }
        }
    }
    
    ; ===== PROPMOD CONTROL =====
    ; Use MyShip:GetModules + GroupID check for reliable propmod detection
    ; GroupID 46 = Afterburner, GroupID 51 = Microwarpdrive
    ; This is more reliable than string name matching
    variable bool PropModWantActive = FALSE
    variable int PropModLastToggle = 0

    method ControlPropMod(bool shouldBeActive, string currentAction)
    {
        ; Skip during dock/undock/autopilot
        if ${currentAction.Equal["DOCK"]} || ${currentAction.Equal["UNDOCK"]} || ${currentAction.Equal["AUTOPILOT"]}
            return

        if !${Me.InSpace}
            return

        ; Only act on state CHANGE (prevents spam)
        if ${shouldBeActive} == ${This.PropModWantActive}
            return

        ; Rate limit: minimum 2 seconds between toggles
        if ${Math.Calc[${LavishScript.RunningTime} - ${This.PropModLastToggle}]} < 2000
            return

        ; State changed - find and control the propmod directly
        This.PropModWantActive:Set[${shouldBeActive}]
        This.PropModLastToggle:Set[${LavishScript.RunningTime}]

        ; Get all ship modules and find propmod by GroupID
        ; GroupID 46 = Afterburner, GroupID 51 = Microwarpdrive
        variable index:module ShipModules
        variable int i
        variable int ModuleCount
        variable int GroupID

        MyShip:GetModules[ShipModules]
        ModuleCount:Set[${ShipModules.Used}]

        for (i:Set[1]; ${i} <= ${ModuleCount}; i:Inc)
        {
            if !${ShipModules[${i}](exists)}
                continue

            ; Check GroupID - 46 = Afterburner, 51 = MWD
            GroupID:Set[${ShipModules[${i}].ToItem.GroupID}]
            if ${GroupID} != 46 && ${GroupID} != 51
                continue

            ; Found a propmod - check if it's online
            if !${ShipModules[${i}].IsOnline}
            {
                echo "SDC Navigation: PropMod ${ShipModules[${i}].ToItem.Name} is offline!"
                continue
            }

            ; Activate or deactivate based on desired state
            if ${shouldBeActive}
            {
                if !${ShipModules[${i}].IsActive}
                {
                    echo "SDC Navigation: Activating ${ShipModules[${i}].ToItem.Name}"
                    ShipModules[${i}]:Activate
                }
                else
                {
                    echo "SDC Navigation: ${ShipModules[${i}].ToItem.Name} already active"
                }
            }
            else
            {
                if ${ShipModules[${i}].IsActive}
                {
                    echo "SDC Navigation: Deactivating ${ShipModules[${i}].ToItem.Name}"
                    ShipModules[${i}]:Deactivate
                }
                else
                {
                    echo "SDC Navigation: ${ShipModules[${i}].ToItem.Name} already inactive"
                }
            }

            ; Found and processed a propmod, exit loop
            return
        }

        ; No propmod found
        echo "SDC Navigation: WARNING - No propulsion module found (GroupID 46/51)!"
    }

    method Pulse(int64 _targetID, string _action)
    {
        ; Declare TargetID once at the top to avoid redeclaration errors
        variable int64 TargetID = ${_targetID}
        
        ; ===== HANDLE SPECIAL ACTIONS FIRST =====
        ; These actions skip normal following behavior
        
        ; Handle UNDOCK - only execute once when action changes
        if ${_action.Equal["UNDOCK"]}
        {
            ; Only process undock command if action changed
            if !${_action.Equal[${This.LastAction}]}
            {
                ; Only undock if in station, ignore if already in space
                if ${Me.InStation}
                {
                    echo "SDC Navigation: Undocking..."
                    EVE:Execute[CmdExitStation]
                }
                This.LastAction:Set["${_action}"]
            }
            ; Skip following during undock transition
            return
        }
        
        ; Handle DOCK - only execute once when action changes
        if ${_action.Equal["DOCK"]}
        {
            ; Only process dock command if action changed
            if !${_action.Equal[${This.LastAction}]}
            {
                if ${Me.InSpace} && ${TargetID} > 0 && ${Entity[${TargetID}](exists)}
                {
                    echo "SDC Navigation: Docking at ${Entity[${TargetID}].Name}..."
                    Entity[${TargetID}]:Dock
                }
                elseif ${Me.InStation}
                {
                    echo "SDC Navigation: Already in station, ignoring DOCK command"
                }
                This.LastAction:Set["${_action}"]
            }
            ; Skip following during dock transition
            return
        }
        
        ; Handle AUTOPILOT - only activate once when action changes
        if ${_action.Equal["AUTOPILOT"]}
        {
            ; Only process autopilot command if action changed
            if !${_action.Equal[${This.LastAction}]}
            {
                echo "SDC Navigation: ============================================"
                echo "SDC Navigation: AUTOPILOT ACTION RECEIVED"
                
                variable index:int MyDestinationPath
                EVE:GetToDestinationPath[MyDestinationPath]
                
                if ${MyDestinationPath.Used} > 0
                {
                    echo "SDC Navigation: Destination path has ${MyDestinationPath.Used} waypoints"
                    if !${Me.AutoPilotOn}
                    {
                        echo "SDC Navigation: Activating autopilot..."
                        EVE:Execute[CmdToggleAutopilot]
                        echo "SDC Navigation: Autopilot activated!"
                    }
                    else
                    {
                        echo "SDC Navigation: Autopilot already active"
                    }
                }
                else
                {
                    echo "SDC Navigation: WARNING - No destination set! Cannot activate autopilot."
                }
                
                echo "SDC Navigation: ============================================"
                This.LastAction:Set["${_action}"]
            }
            ; Skip following during autopilot
            return
        }
        
        ; ===== DEFAULT BEHAVIOR: ALWAYS FOLLOW MASTER WHEN IN SPACE =====
        ; This is the CONTINUOUS default - happens every pulse when in space
        ; and not doing UNDOCK/DOCK/AUTOPILOT
        
        ; Must be in space to follow
        if !${Me.InSpace}
            return
        
        ; Track action changes for logging
        if !${_action.Equal[${This.LastAction}]}
        {
            echo "SDC Navigation: Action changed to ${_action}"
            This.LastAction:Set["${_action}"]
        }
        
        ; Need a valid target ID (master's ship)
        if ${TargetID} <= 0
        {
            return
        }
        
        ; Target entity must exist in space
        if !${Entity[${TargetID}](exists)}
        {
            return
        }
        
        ; Track warp state - reset following when warp ends
        variable bool IsWarping = FALSE
        if ${Me.ToEntity.Mode} == 3
        {
            IsWarping:Set[TRUE]
        }
        
        ; If we just exited warp, reset the follow target so we re-issue keep-at-range
        if ${This.WasWarping} && !${IsWarping}
        {
            echo "SDC Navigation: Warp ended - will re-issue keep-at-range"
            This.LastFollowingTargetID:Set[0]
        }
        This.WasWarping:Set[${IsWarping}]
        
        ; Don't issue keep-at-range while warping
        if ${IsWarping}
        {
            return
        }
        
        ; === CONTINUOUS KEEP-AT-RANGE ===
        ; Only re-issue keep-at-range if target changed or we're not already following
        if ${TargetID} != ${This.LastFollowingTargetID}
        {
            echo "SDC Navigation: Keep-at-range ${This.KeepAtRangeDistance}m on ${Entity[${TargetID}].Name} (ID: ${TargetID})"
            Entity[${TargetID}]:KeepAtRange[${This.KeepAtRangeDistance}]
            This.LastFollowingTargetID:Set[${TargetID}]
        }
    }
}
