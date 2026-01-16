; =====================================================================
; SDC Master - Fleet Command Relay System
; =====================================================================
; PURPOSE: Broadcasts fleet commands to slave clients via LavishScript relay
;
; COMMANDS BROADCASTED:
;   - SDC_SetTarget: Target ID for slaves to follow
;   - SDC_SetAction: Action state (UNDOCK, IDLE, ORBIT, COMBAT, AUTOPILOT, FOLLOW)
;   - SDC_SetDestination: Destination system/entity ID for navigation
;   - SDC_SetPropMod: Propulsion module on/off state
;   - SDC_ActivateGate: Triggers slaves to activate nearest acceleration gate
;
; RELAY PATTERN:
;   - Master detects changes in target/action
;   - Broadcasts to "all other" sessions via -event
;   - Slaves listen and update their local state
;
; USAGE:
;   1. Start slaves first (they must be listening)
;   2. Start master
;   3. Master will broadcast undock, targets, and actions automatically
; =====================================================================

objectdef sdc_master
{
    ; ===== STATE TRACKING =====
    variable int64 LastTargetID = -1
    variable string LastAction = ""
    variable bool IsRunning = FALSE
    
    ; Station/Space transition detection
    variable bool WasInSpace = FALSE
    variable bool WasInStation = FALSE
    
    ; Autopilot synchronization
    variable int LastDestinationSystemID = -1
    variable int64 LastDestinationEntityID = -1
    variable bool LastAutoPilotOn = FALSE
    
    ; Propmod synchronization
    variable bool LastPropModOn = FALSE

    ; Acceleration gate tracking
    variable int64 TrackedGateID = 0        ; Gate we're currently near (to detect activation)
    variable float TrackedGateLastDistance = 0  ; Last known distance to tracked gate
    variable int LastGateBroadcastTime = 0

    ; Pulse timing
    variable int LastPulseTime = 0
    variable int PulseInterval = 500  ; milliseconds between broadcasts

    ; ===== INITIALIZATION =====
    method Initialize()
    {
        This.IsRunning:Set[TRUE]
        echo "SDC Master: Initialized"
        echo "SDC Master: Will broadcast to all other sessions"
        
        ; Start in appropriate state based on location
        if ${Me.InStation}
        {
            This.WasInStation:Set[TRUE]
            This.WasInSpace:Set[FALSE]
        }
        elseif ${Me.InSpace}
        {
            This.WasInSpace:Set[TRUE]
            This.WasInStation:Set[FALSE]
        }
        
        ; Initialize autopilot tracking
        if ${Me.SolarSystemID(exists)}
        {
            This.LastDestinationSystemID:Set[-1]
        }
        if ${Me.AutoPilotOn(exists)}
        {
            This.LastAutoPilotOn:Set[${Me.AutoPilotOn}]
        }
    }
    
    method Shutdown()
    {
        This.IsRunning:Set[FALSE]
        
        ; Broadcast final IDLE command to fleet
        echo "SDC Master: Broadcasting final IDLE to fleet"
        relay "all other" -noredirect "Event[SDC_SetAction]:Execute[\"IDLE\"]"
    }

    ; ===== MAIN PULSE =====
    method Pulse()
    {
        ; Safety checks
        if !${This.IsRunning}
            return

        if !${ISXEVE.IsReady}
            return

        ; Throttle pulse to avoid spam (only pulse every 500ms)
        if ${Math.Calc[${LavishScript.RunningTime} - ${This.LastPulseTime}]} < ${This.PulseInterval}
            return
            
        This.LastPulseTime:Set[${LavishScript.RunningTime}]

        ; ===== HANDLE STATION =====
        if ${Me.InStation}
        {
            ; === DETECT DOCK TRANSITION ===
            ; If we were in space and now in station, broadcast DOCK with station ID
            if ${This.WasInSpace} && !${This.WasInStation}
            {
                echo "SDC Master: DOCK DETECTED at Station ${Me.StationID}"
                This.WasInSpace:Set[FALSE]
                This.WasInStation:Set[TRUE]
                ; Broadcast DOCK action with station ID as target
                This:BroadcastTarget[${Me.StationID}]
                This:BroadcastAction["DOCK"]
                return
            }
            
            This.WasInStation:Set[TRUE]
            This.WasInSpace:Set[FALSE]
            
            ; Clear target when docked
            if ${This.LastTargetID} != -1
            {
                This.LastTargetID:Set[-1]
                This:BroadcastTarget[-1]
            }
            
            ; Set to IDLE in station
            if !${This.LastAction.Equal["IDLE"]}
            {
                This.LastAction:Set["IDLE"]
                This:BroadcastAction["IDLE"]
            }

            ; Also detect destination changes while docked (useful if user sets destination in station)
            This:DetectAndBroadcastAutopilot[]

            return
        }
        
        ; ===== HANDLE SPACE =====
        if ${Me.InSpace}
        {
            
            ; === DETECT UNDOCK TRANSITION ===
            ; If we were in station and now in space, broadcast UNDOCK
            if ${This.WasInStation} && !${This.WasInSpace}
            {
                echo "SDC Master: UNDOCK DETECTED"
                This.WasInStation:Set[FALSE]
                This.WasInSpace:Set[TRUE]
                This:BroadcastAction["UNDOCK"]
                return
            }
            
            This.WasInSpace:Set[TRUE]

            ; === DETECT AND BROADCAST TARGET ===
            This:DetectAndBroadcastTarget[]
            
            ; === DETECT AND BROADCAST ACTION ===
            This:DetectAndBroadcastAction[]
            
            ; === DETECT AND BROADCAST AUTOPILOT STATE ===
            This:DetectAndBroadcastAutopilot[]
            
            ; === DETECT AND BROADCAST PROPMOD STATE ===
            This:DetectAndBroadcastPropMod[]

            ; === DETECT AND BROADCAST ACCELERATION GATE ACTIVATION ===
            This:DetectAndBroadcastGateActivation[]
        }
    }

    ; ===== TARGET DETECTION =====
    method DetectAndBroadcastTarget()
    {
        variable int64 CurrentTargetID = -1
        
        ; Always broadcast master's own ship ID so slaves can follow
        ; Slaves will keep at range of this entity ID automatically
        if ${MyShip.ToEntity.ID} > 0
        {
            CurrentTargetID:Set[${MyShip.ToEntity.ID}]
        }
        
        ; ALWAYS broadcast target every pulse for continuous following
        ; Slaves need to receive master's ship ID continuously, not just on changes
        ; This ensures slaves can follow even if they miss the first broadcast
        if ${CurrentTargetID} > 0
        {
            This:BroadcastTarget[${CurrentTargetID}]
        }
        
        ; Track for internal state
        This.LastTargetID:Set[${CurrentTargetID}]
    }

    ; ===== ACTION DETECTION =====
    method DetectAndBroadcastAction()
    {
        variable string CurrentAction = "FOLLOW"
        
        ; Default action in space is FOLLOW (keep at range of master)
        ; Slaves will automatically keep at range unless told otherwise
        
        ; Check for hostile NPC engagement (for future combat system)
        if ${Me.ActiveTarget(exists)} && ${Entity[${Me.ActiveTarget.ID}].IsNPC}
        {
            ; Could add COMBAT action here in the future
            ; For now, just maintain FOLLOW
        }
        
        ; Broadcast if action changed
        if !${CurrentAction.Equal["${This.LastAction}"]}
        {
            This.LastAction:Set["${CurrentAction}"]
            This:BroadcastAction["${CurrentAction}"]
        }
    }

    ; ===== AUTOPILOT SYNCHRONIZATION =====
    method DetectAndBroadcastAutopilot()
    {
        ; Get the current destination path to find destination system ID
        variable index:int DestinationPath
        variable int CurrentDestinationSystemID = -1

        ; Get the destination path (returns list of solar system IDs in route)
        EVE:GetToDestinationPath[DestinationPath]
        
        ; If we have a destination path, the last system is our destination
        if ${DestinationPath.Used} > 0
        {
            ; Try to get the last element (could be system ID or entity ID like station)
            variable int64 rawDest = 0
            rawDest:Set[${DestinationPath.Get[${DestinationPath.Used}]}]

            ; Heuristic classification:
            ; - Station/structure IDs are typically > 60,000,000
            ; - System IDs are typically in the 30,000,000 range
            ; Prefer range-based classification for remote stations (Entity[...] may not exist locally)
            variable bool isStation = FALSE
            variable bool isSystem = FALSE
            variable int derivedSys = -1

            if ${rawDest} > 60000000
            {
                isStation:Set[TRUE]
            }
            elseif ${rawDest} > 30000000 && ${rawDest} < 40000000
            {
                isSystem:Set[TRUE]
            }

            if ${isStation}
            {
                ; If a local station TLO is available, we can try to inspect it, but
                ; some station types do not expose SolarSystemID. To avoid crashes,
                ; do NOT access SolarSystemID directly. Instead, if we can safely
                ; obtain the system, use it; otherwise fallback to entity-only.
                variable bool foundSys = FALSE

                ; We could attempt to derive system in future with a safe API, but
                ; for now, default to broadcasting the station entity only.
                CurrentDestinationSystemID:Set[-1]
            }
            elseif ${isSystem}
            {
                CurrentDestinationSystemID:Set[${rawDest}]
                ; Clear rawDest to avoid broadcasting as entity
                rawDest:Set[0]
            }
            else
            {
                ; Unknown range - fallback to Entity check
                if ${Entity[${rawDest}](exists)} && ${Entity[${rawDest}].SolarSystemID(exists)}
                {
                    CurrentDestinationSystemID:Set[${Entity[${rawDest}].SolarSystemID}]
                }
                else
                {
                    CurrentDestinationSystemID:Set[${rawDest}]
                    rawDest:Set[0]
                }
            }
        }

        ; Determine if destination changed (handle station entity changes separately)
        variable bool destinationChanged = FALSE

        ; If rawDest > 0 and in station range, compare entity ID
        if ${rawDest} > 60000000
        {
            if ${rawDest} != ${This.LastDestinationEntityID}
            {
                destinationChanged:Set[TRUE]
                This.LastDestinationEntityID:Set[${rawDest}]
            }
        }
        else
        {
            if ${CurrentDestinationSystemID} != ${This.LastDestinationSystemID}
            {
                destinationChanged:Set[TRUE]
            }
            ; Clear entity ID when destination is a system, not a station
            ; This prevents stale station IDs from blocking future station broadcasts
            This.LastDestinationEntityID:Set[0]
        }

        if ${destinationChanged}
        {
            This.LastDestinationSystemID:Set[${CurrentDestinationSystemID}]

            ; If rawDest is a station (60M+), broadcast system first (if available), then station entity
            if ${rawDest} > 60000000
            {
                echo "SDC Master: ============================================"
                echo "SDC Master: DESTINATION DETECTED: Station ID ${rawDest}"
                if ${CurrentDestinationSystemID} > 0
                {
                    echo "SDC Master: Also broadcasting parent system ID ${CurrentDestinationSystemID} to fleet"
                    This:BroadcastDestinationTyped[${CurrentDestinationSystemID}, "system"]
                }
                echo "SDC Master: Broadcasting station destination to fleet..."
                This:BroadcastDestinationTyped[${rawDest}, "entity"]
                echo "SDC Master: ============================================"
            }
            elseif ${CurrentDestinationSystemID} > 0
            {
                echo "SDC Master: ============================================"
                echo "SDC Master: DESTINATION DETECTED: System ID ${CurrentDestinationSystemID}"
                echo "SDC Master: Broadcasting system destination to fleet..."
                This:BroadcastDestinationTyped[${CurrentDestinationSystemID}, "system"]
                echo "SDC Master: ============================================"
            }
            else
            {
                echo "SDC Master: Destination cleared"
                This:BroadcastDestinationTyped[-1, "system"]
            }
        }
        
        ; Check if autopilot state changed
        variable bool CurrentAutoPilotOn = FALSE
        if ${Me.AutoPilotOn(exists)}
        {
            CurrentAutoPilotOn:Set[${Me.AutoPilotOn}]
        }
        
        if ${CurrentAutoPilotOn} != ${This.LastAutoPilotOn}
        {
            This.LastAutoPilotOn:Set[${CurrentAutoPilotOn}]
            
            if ${CurrentAutoPilotOn}
            {
                echo "SDC Master: ============================================"
                echo "SDC Master: AUTOPILOT ACTIVATED"
                echo "SDC Master: Broadcasting autopilot state to fleet..."
                This:BroadcastAction["AUTOPILOT"]
                echo "SDC Master: ============================================"
            }
            else
            {
                echo "SDC Master: Autopilot deactivated"
            }
        }
    }

    ; ===== BROADCAST METHODS =====
    method BroadcastDestination(int destinationSystemID)
    {
        ; Backward compatible - broadcast as system ID
        This:BroadcastDestinationTyped[${destinationSystemID}, "system"]
    }

    method BroadcastDestinationTyped(int destinationID, string destType)
    {
        if ${destinationID} > 0
        {
            echo "SDC Master: Broadcasting Destination [${destinationID}] (type=${destType})"
        }
        else
        {
            echo "SDC Master: Broadcasting Destination [CLEARED] (type=${destType})"
        }

        ; Send both id and type so slaves know whether it's a system or an entity/station
        relay "all other" -noredirect "Event[SDC_SetDestination]:Execute[${destinationID},\"${destType}\"]"
    }
    
    method BroadcastTarget(int64 targetID)
    {
        ; Only log when target changes to reduce spam
        ; (we broadcast every pulse but only log on change)
        if ${targetID} != ${This.LastTargetID}
        {
            if ${targetID} > 0
            {
                echo "SDC Master: Broadcasting Target [${targetID}] - ${Entity[${targetID}].Name}"
            }
            else
            {
                echo "SDC Master: Broadcasting Target [NONE]"
            }
        }
        
        ; Broadcast to all other sessions every pulse for continuous following
        ; Use -noredirect to prevent relay loops
        ; Execute the event directly on remote session
        relay "all other" -noredirect "Event[SDC_SetTarget]:Execute[${targetID}]"
    }
    
    method BroadcastAction(string action)
    {
        echo "SDC Master: Broadcasting Action [${action}]"
        
        ; Broadcast to all other sessions
        relay "all other" -noredirect "Event[SDC_SetAction]:Execute[\"${action}\"]"
    }
    
    ; ===== PROPMOD DETECTION AND BROADCAST =====
    method DetectAndBroadcastPropMod()
    {
        ; Must be in space to detect propmod
        if !${Me.InSpace}
            return
        
        ; Use GetModules method to get all modules into an index
        ; This is more reliable than accessing individual slots
        variable bool CurrentPropModOn = FALSE
        variable index:module ShipModules
        variable int i
        variable int ModuleCount
        
        ; Populate the index with all ship modules
        MyShip:GetModules[ShipModules]
        ModuleCount:Set[${ShipModules.Used}]
        
        ; Iterate through all modules looking for active propmod
        for (i:Set[1]; ${i} <= ${ModuleCount}; i:Inc)
        {
            ; GroupID 46 = Propulsion Module (covers AB and MWD)
            if ${ShipModules[${i}].ToItem.GroupID} == 46
            {
                if ${ShipModules[${i}].IsActive}
                {
                    CurrentPropModOn:Set[TRUE]
                    break
                }
            }
        }
        
        ; Broadcast if state changed
        if ${CurrentPropModOn} != ${This.LastPropModOn}
        {
            This.LastPropModOn:Set[${CurrentPropModOn}]
            This:BroadcastPropMod[${CurrentPropModOn}]
        }
    }
    
    method BroadcastPropMod(bool isActive)
    {
        if ${isActive}
        {
            echo "SDC Master: Broadcasting PropMod [ON]"
        }
        else
        {
            echo "SDC Master: Broadcasting PropMod [OFF]"
        }

        relay "all other" -noredirect "Event[SDC_SetPropMod]:Execute[${isActive}]"
    }

    ; ===== ACCELERATION GATE DETECTION AND BROADCAST =====
    ; Detects when master activates an acceleration gate and broadcasts to slaves
    ;
    ; DETECTION STRATEGY: Track distance jumps (gates don't disappear, they stay on grid but far away)
    ; 1. If we're within 2600m of an acceleration gate, track its ID and distance
    ; 2. On next pulse, if distance jumped from <2600m to >3000m, we warped through it
    ;    (Using 3000m to catch intermediate distance readings before "too far" logic clears tracking)
    ; 3. Also handle case where gate actually disappears (different pocket scenarios)
    method DetectAndBroadcastGateActivation()
    {
        ; Must be in space
        if !${Me.InSpace}
            return

        ; ===== STEP 1: Check if we're tracking a gate and detect activation =====
        if ${This.TrackedGateID} > 0
        {
            ; Check if the gate we were near still exists
            if ${Entity[${This.TrackedGateID}](exists)}
            {
                variable float CurrentGateDistance = ${Entity[${This.TrackedGateID}].Distance}

                ; If we were close (<2600m) and now far (>3000m), we warped through
                ; NOTE: Using 3000m threshold instead of 10000m because the gate warp can have
                ; intermediate distance readings (e.g., 0m -> 4910m -> 18M meters). We need to
                ; catch the jump BEFORE the "too far, clear tracking" logic fires.
                if ${This.TrackedGateLastDistance} < 2600 && ${CurrentGateDistance} > 3000
                {
                    echo "SDC Master: ACCELERATION GATE ACTIVATED!"
                    echo "SDC Master: Broadcasting gate activation to fleet..."

                    This:BroadcastGateActivation[]

                    ; Clear tracked gate after broadcasting
                    This.TrackedGateID:Set[0]
                    This.TrackedGateLastDistance:Set[0]
                    return
                }

                ; Update last known distance
                This.TrackedGateLastDistance:Set[${CurrentGateDistance}]
            }
            else
            {
                ; Gate actually disappeared (rare but possible) - also broadcast
                echo "SDC Master: ACCELERATION GATE ACTIVATED!"
                echo "SDC Master: Broadcasting gate activation to fleet..."

                This:BroadcastGateActivation[]

                ; Clear tracked gate after broadcasting
                This.TrackedGateID:Set[0]
                This.TrackedGateLastDistance:Set[0]
                return
            }
        }

        ; ===== STEP 2: Find and track nearby gates =====
        ; GroupID 366 = Acceleration Gate
        if ${Entity[GroupID = 366](exists)}
        {
            variable int64 NearestGateID = ${Entity[GroupID = 366].ID}
            variable float GateDist = ${Entity[${NearestGateID}].Distance}

            ; If within activation range (2600m), start tracking this gate
            if ${GateDist} < 2600
            {
                ; Start tracking new gate (silently)
                if ${This.TrackedGateID} != ${NearestGateID}
                {
                    This.TrackedGateID:Set[${NearestGateID}]
                    This.TrackedGateLastDistance:Set[${GateDist}]
                }
            }
            else
            {
                ; Gate exists but we're not close enough - clear tracking only if we WERE tracking this gate
                ; Don't clear if TrackedGateID is already 0 or if it's a different gate (from old pocket)
                if ${This.TrackedGateID} > 0 && ${This.TrackedGateID} == ${NearestGateID}
                {
                    This.TrackedGateID:Set[0]
                    This.TrackedGateLastDistance:Set[0]
                }
            }
        }
        else
        {
            ; No gates on grid - clear stale tracking silently
            if ${This.TrackedGateID} > 0
            {
                This.TrackedGateID:Set[0]
                This.TrackedGateLastDistance:Set[0]
            }
        }
    }

    method BroadcastGateActivation()
    {
        ; Cooldown check - don't spam gate activations
        variable int TimeSinceLastBroadcast = ${Math.Calc[${LavishScript.RunningTime} - ${This.LastGateBroadcastTime}]}
        if ${TimeSinceLastBroadcast} < 5000
        {
            return
        }

        echo "SDC Master: Broadcasting Gate Activation"
        This.LastGateBroadcastTime:Set[${LavishScript.RunningTime}]

        ; Broadcast to all other sessions
        relay "all other" -noredirect "Event[SDC_ActivateGate]:Execute[]"
    }
}

; ===== GLOBAL INSTANCE =====
variable sdc_master Master

; ===== MAIN ENTRY POINT =====
function main()
{
    ; Wait for ISXEVE
    while !${ISXEVE.IsReady}
    {
        echo "SDC Master: Waiting for ISXEVE..."
        wait 10
    }

    ; Wait for character and ship
    while !${Me(exists)} || !${MyShip(exists)}
    {
        echo "SDC Master: Waiting for character and ship..."
        wait 10
    }

    echo "SDC Master: Starting for ${Me.Name}"
    Master:Initialize
    
    ; Load LGUI2 UI package (JSON) if it exists
    variable jsonvalue uiCheckFile
    if ${uiCheckFile:ParseFile["${Script.CurrentDirectory}/SDC_UI.json"](exists)}
    {
        LGUI2:LoadPackageFile["${Script.CurrentDirectory}/SDC_UI.json"]
    }
    
    ; Main loop
    while 1
    {
        if !${Script.Paused}
        {
            Master:Pulse
        }
        waitframe
    }
}

; ===== CLEANUP =====
function atexit()
{
    Master:Shutdown
    echo "SDC Master: Shutdown complete"
}
