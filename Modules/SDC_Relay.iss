; =====================================================================
; SDC Relay Module - Slave Command Receiver
; =====================================================================
; PURPOSE: Receives and stores commands from SDC Master via LavishScript relay
;
; EVENTS RECEIVED:
;   - SDC_SetTarget: Target ID from master
;   - SDC_SetAction: Action command (UNDOCK, IDLE, ORBIT, COMBAT)
;
; RELAY PATTERN:
;   - Register custom events globally
;   - Attach atom handlers to events
;   - Store received values in relay object
;   - Other modules read from relay object
;
; USAGE:
;   This module is included by SDC.iss (slave entry point)
;   Other slave modules read TargetID and Action from Relay object
;
; THREAD-SAFE:
;   Event handlers execute on main thread automatically
;   No locking required for variable access
; =====================================================================

objectdef sdc_relay
{
    ; ===== STORED COMMAND STATE =====
    ; These variables hold the latest commands from master
    variable int64 TargetID = 0          ; Current target entity ID from master
    variable string Action = "IDLE"       ; Current action: UNDOCK, IDLE, ORBIT, COMBAT
    variable int DestinationSystemID = -1 ; Current destination system ID from master
    variable int64 DestinationEntityID = -1 ; Current destination entity ID (station) from master
    variable bool PropModOn = FALSE       ; Propmod state from master
    
    ; Timestamps for debugging
    variable int LastTargetUpdate = 0
    variable int LastActionUpdate = 0
    variable int LastDestinationUpdate = 0
    variable int LastPropModUpdate = 0
    
    ; Statistics
    variable int TargetUpdates = 0
    variable int ActionUpdates = 0
    variable int DestinationUpdates = 0
    variable int PropModUpdates = 0

    ; ===== INITIALIZATION =====
    method Initialize()
    {
        echo "SDC Relay: Initializing..."
        
        ; STEP 1: Register events globally
        ; This creates the event in LavishScript's event system
        ; Events must be registered BEFORE attaching handlers
        LavishScript:RegisterEvent[SDC_SetTarget]
        LavishScript:RegisterEvent[SDC_SetAction]
        LavishScript:RegisterEvent[SDC_SetDestination]
        LavishScript:RegisterEvent[SDC_SetPropMod]
        
        echo "SDC Relay: Events registered"
        
        ; STEP 2: Attach handler atoms to events
        ; When event fires, the global atoms will be called
        Event[SDC_SetTarget]:AttachAtom[SDC_OnSetTarget]
        Event[SDC_SetAction]:AttachAtom[SDC_OnSetAction]
        Event[SDC_SetDestination]:AttachAtom[SDC_OnSetDestination]
        Event[SDC_SetPropMod]:AttachAtom[SDC_OnSetPropMod]
        
        echo "SDC Relay: Event handlers attached"
        echo "SDC Relay: Ready to receive commands from master"
        echo "SDC Relay: Listening for SDC_SetTarget, SDC_SetAction, SDC_SetDestination, and SDC_SetPropMod events"
    }

    method Shutdown()
    {
        echo "SDC Relay: Shutting down..."
        
        ; CRITICAL: Detach event handlers to prevent crashes
        Event[SDC_SetTarget]:DetachAtom[SDC_OnSetTarget]
        Event[SDC_SetAction]:DetachAtom[SDC_OnSetAction]
        Event[SDC_SetDestination]:DetachAtom[SDC_OnSetDestination]
        Event[SDC_SetPropMod]:DetachAtom[SDC_OnSetPropMod]
        
        echo "SDC Relay: Event handlers detached"
    }

    ; ===== INTERNAL HANDLERS (called by global atoms) =====
    
    method SetTargetFromRelay(int64 targetID)
    {
        ; Only update if changed
        if ${targetID} != ${This.TargetID}
        {
            This.TargetID:Set[${targetID}]
            This.LastTargetUpdate:Set[${LavishScript.RunningTime}]
            This.TargetUpdates:Inc
            
            if ${targetID} > 0 && ${Entity[${targetID}](exists)}
            {
                echo "SDC Relay: Target updated -> [${targetID}] ${Entity[${targetID}].Name}"
            }
            elseif ${targetID} == -1 || ${targetID} == 0
            {
                echo "SDC Relay: Target cleared"
            }
            else
            {
                echo "SDC Relay: Target updated -> [${targetID}] (entity not loaded yet)"
            }
        }
    }
    
    method SetActionFromRelay(string action)
    {
        ; Only update if changed
        if !${action.Equal["${This.Action}"]}
        {
            This.Action:Set["${action}"]
            This.LastActionUpdate:Set[${LavishScript.RunningTime}]
            This.ActionUpdates:Inc
            
            echo "SDC Relay: Action updated -> [${action}]"
            
            ; Log special actions
            switch ${action}
            {
                case UNDOCK
                    echo "SDC Relay: *** MASTER UNDOCKED - Follow when ready ***"
                    break
                case COMBAT
                    echo "SDC Relay: *** MASTER ENGAGING - Join combat ***"
                    break
                case AUTOPILOT
                    echo "SDC Relay: *** MASTER ACTIVATED AUTOPILOT - Following ***"
                    break
                case IDLE
                    echo "SDC Relay: Master idle"
                    break
            }
        }
    }
    
    method SetDestinationFromRelay(int destinationID, string destType)
    {
        ; destType is either "system" or "entity"
        echo "SDC Relay: SetDestinationFromRelay called with ID=${destinationID}, type=${destType}"

        ; If entity type, store as DestinationEntityID and attempt to derive system ID
        if ${destType.Equal["entity"]}
        {
            This.DestinationEntityID:Set[${destinationID}]
            ; Try to extract system ID from entity
            if ${Entity[${destinationID}](exists)} && ${Entity[${destinationID}].SolarSystemID(exists)}
            {
                variable int derivedSys = ${Entity[${destinationID}].SolarSystemID}
                This.DestinationSystemID:Set[${derivedSys}]
                echo "SDC Relay: Derived system ID ${derivedSys} from entity ${destinationID}"
            }
            else
            {
                echo "SDC Relay: Could not derive system ID from entity ${destinationID}"
                This.DestinationSystemID:Set[-1]
            }
        }
        else
        {
            ; System type - set system ID and clear entity field
            This.DestinationSystemID:Set[${destinationID}]
            This.DestinationEntityID:Set[-1]
        }

        This.LastDestinationUpdate:Set[${LavishScript.RunningTime}]
        This.DestinationUpdates:Inc

        if ${This.DestinationEntityID} > 0
        {
            echo "SDC Relay: Destination updated -> Entity ID [${This.DestinationEntityID}] (System ${This.DestinationSystemID})"
        }
        elseif ${This.DestinationSystemID} > 0
        {
            echo "SDC Relay: Destination updated -> System ID [${This.DestinationSystemID}]"
        }
        else
        {
            echo "SDC Relay: Destination cleared"
        }
    }

    ; Handler for propmod state from master
    method SetPropModFromRelay(bool isActive)
    {
        if ${isActive} != ${This.PropModOn}
        {
            This.PropModOn:Set[${isActive}]
            This.LastPropModUpdate:Set[${LavishScript.RunningTime}]
            This.PropModUpdates:Inc
            
            if ${isActive}
            {
                echo "SDC Relay: PropMod updated -> [ON]"
            }
            else
            {
                echo "SDC Relay: PropMod updated -> [OFF]"
            }
        }
    }

    ; ===== PUBLIC ACCESSORS =====
    ; Other modules call these to read current command state
    
    ; Get current target ID
    member:int64 GetTargetID()
    {
        return ${This.TargetID}
    }
    
    ; Get current action
    member:string GetAction()
    {
        return ${This.Action}
    }
    
    ; Get current destination system ID
    member:int GetDestinationSystemID()
    {
        return ${This.DestinationSystemID}
    }

    ; Get current destination entity ID (station) if present
    member:int GetDestinationEntityID()
    {
        return ${This.DestinationEntityID}
    }
    
    ; Get current propmod state from master
    member:bool GetPropModOn()
    {
        return ${This.PropModOn}
    }
    
    ; Check if we have a valid target
    member:bool HasTarget()
    {
        return ${This.TargetID} > 0 && ${Entity[${This.TargetID}](exists)}
    }
    
    ; Get target entity (if exists)
    member:entity GetTargetEntity()
    {
        if ${This.HasTarget}
        {
            return ${Entity[${This.TargetID}]}
        }
    }

    ; ===== DIAGNOSTIC METHODS =====
    
    ; Print current relay state
    method PrintStatus()
    {
        echo "===== SDC RELAY STATUS ====="
        echo "Target ID: ${This.TargetID}"
        
        if ${This.HasTarget}
        {
            echo "Target Entity: ${This.GetTargetEntity.Name}"
            echo "Target Distance: ${This.GetTargetEntity.Distance.Int}m"
        }
        else
        {
            echo "Target Entity: NONE"
        }
        
        echo "Action: ${This.Action}"
        echo "Destination System ID: ${This.DestinationSystemID}"
        echo "Target Updates: ${This.TargetUpdates}"
        echo "Action Updates: ${This.ActionUpdates}"
        echo "Destination Updates: ${This.DestinationUpdates}"
        
        if ${This.LastTargetUpdate} > 0
        {
            variable int TimeSinceTarget = ${Math.Calc[${LavishScript.RunningTime} - ${This.LastTargetUpdate}].Int}
            echo "Last Target Update: ${Math.Calc[${TimeSinceTarget} / 1000].Int}s ago"
        }
        
        if ${This.LastActionUpdate} > 0
        {
            variable int TimeSinceAction = ${Math.Calc[${LavishScript.RunningTime} - ${This.LastActionUpdate}].Int}
            echo "Last Action Update: ${Math.Calc[${TimeSinceAction} / 1000].Int}s ago"
        }
        
        echo "============================"
    }
    
    ; Verify relay is working
    method VerifyRelay()
    {
        echo "===== RELAY VERIFICATION ====="
        echo "SDC_SetTarget registered: ${LavishScript.RegisteredEvent[SDC_SetTarget](exists)}"
        echo "SDC_SetAction registered: ${LavishScript.RegisteredEvent[SDC_SetAction](exists)}"
        echo "SDC_SetDestination registered: ${LavishScript.RegisteredEvent[SDC_SetDestination](exists)}"
        echo "SDC_SetTarget has handlers: ${Event[SDC_SetTarget].NumAttachments}"
        echo "SDC_SetAction has handlers: ${Event[SDC_SetAction].NumAttachments}"
        echo "SDC_SetDestination has handlers: ${Event[SDC_SetDestination].NumAttachments}"
        echo "=============================="
    }
}

; ===== RELAY TESTING =====
; These functions allow testing relay without master
; Usage: call SDC_TestTarget 123456
;        call SDC_TestAction "COMBAT"

function SDC_TestTarget(int64 targetID)
{
    echo "TEST: Simulating master broadcast - Target [${targetID}]"
    Event[SDC_SetTarget]:Execute[${targetID}]
}

function SDC_TestAction(string action)
{
    echo "TEST: Simulating master broadcast - Action [${action}]"
    Event[SDC_SetAction]:Execute["${action}"]
}

; ===== GLOBAL EVENT HANDLERS =====
; Atoms MUST be global (not inside objectdef)
; They call into the SDC object's relay methods

atom(global) SDC_OnSetTarget(int64 targetID)
{
    ; Call into the relay object
    if ${SDC(exists)}
    {
        SDC.Relay:SetTargetFromRelay[${targetID}]
    }
}

atom(global) SDC_OnSetAction(string action)
{
    ; Call into the relay object
    if ${SDC(exists)}
    {
        SDC.Relay:SetActionFromRelay["${action}"]
    }
}

atom(global) SDC_OnSetDestination(int destinationID, string destType)
{
    ; Call into the relay object
    if ${SDC(exists)}
    {
        SDC.Relay:SetDestinationFromRelay[${destinationID}, "${destType}"]
    }
}

atom(global) SDC_OnSetPropMod(bool isActive)
{
    ; Call into the relay object
    if ${SDC(exists)}
    {
        SDC.Relay:SetPropModFromRelay[${isActive}]
    }
}
