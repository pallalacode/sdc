; =====================================================================
; SDC Acceleration Gate Module - Slave Gate Follower
; =====================================================================
; PURPOSE: Follows master through acceleration gates
;
; EVENT RECEIVED:
;   - SDC_ActivateGate: Triggered when master activates an acceleration gate
;
; BEHAVIOR:
;   - When event received, finds acceleration gate on grid
;   - Activates the gate (game auto-approaches when activating)
;   - Uses Entity:Activate to trigger the gate
;
; NOTES:
;   - Acceleration gates have GroupID 366 (categoryID 6 = Celestial)
;   - Entity:Activate triggers the gate, game handles approach automatically
;   - Only activates if we're in space and gate exists on grid
; =====================================================================

objectdef sdc_acceleration_gate
{
    ; ===== STATE TRACKING =====
    variable bool GateActivationRequested = FALSE
    variable int LastActivationTime = 0
    variable int ActivationCooldown = 5000  ; 5 second cooldown between activations

    ; ===== INITIALIZATION =====
    method Initialize()
    {
        echo "SDC AccelerationGate: Initializing..."

        ; Register the gate activation event
        LavishScript:RegisterEvent[SDC_ActivateGate]

        ; Attach handler atom
        Event[SDC_ActivateGate]:AttachAtom[SDC_OnActivateGate]

        echo "SDC AccelerationGate: Listening for SDC_ActivateGate events"
    }

    method Shutdown()
    {
        echo "SDC AccelerationGate: Shutting down..."

        ; Detach event handler
        Event[SDC_ActivateGate]:DetachAtom[SDC_OnActivateGate]

        echo "SDC AccelerationGate: Event handler detached"
    }

    ; ===== EVENT HANDLER (called by global atom) =====
    method OnGateActivationReceived()
    {
        echo "SDC AccelerationGate: Gate activation command received from master"
        This.GateActivationRequested:Set[TRUE]
    }

    ; ===== MAIN PULSE =====
    method Pulse(int64 _targetID, string _action)
    {
        ; Must be in space
        if !${Me.InSpace}
            return

        ; Skip if ISXEVE not ready
        if !${ISXEVE.IsReady}
            return

        ; Check if gate activation was requested
        if !${This.GateActivationRequested}
            return

        ; Cooldown check to prevent spam (check BEFORE clearing flag so we can retry)
        if ${Math.Calc[${LavishScript.RunningTime} - ${This.LastActivationTime}]} < ${This.ActivationCooldown}
        {
            ; Clear the flag - we're on cooldown, don't need to retry
            This.GateActivationRequested:Set[FALSE]
            echo "SDC AccelerationGate: Activation on cooldown, skipping"
            return
        }

        ; Don't activate while warping - but KEEP the flag so we retry after warp
        if ${Me.ToEntity.Mode} == 3
        {
            echo "SDC AccelerationGate: Currently warping, will retry after warp completes"
            return
        }

        ; Clear the request flag NOW (we're about to process it)
        This.GateActivationRequested:Set[FALSE]

        ; Find and activate the acceleration gate
        This:FindAndActivateGate
    }

    ; ===== GATE DETECTION AND ACTIVATION =====
    method FindAndActivateGate()
    {
        echo "SDC AccelerationGate: Searching for acceleration gate on grid..."

        ; Get all entities on grid
        variable index:entity Entities
        variable int i
        variable int EntityCount

        ; Query for acceleration gates (GroupID 366)
        ; Acceleration gates are in Category 6 (Celestial), Group 366 (Acceleration Gate)
        EVE:QueryEntities[Entities, "GroupID = 366"]
        EntityCount:Set[${Entities.Used}]

        if ${EntityCount} == 0
        {
            echo "SDC AccelerationGate: No acceleration gates found on grid"
            return
        }

        echo "SDC AccelerationGate: Found ${EntityCount} acceleration gate(s)"

        ; Find the closest gate
        variable int64 ClosestGateID = 0
        variable float ClosestDistance = 999999999
        variable float CurrentDistance

        for (i:Set[1]; ${i} <= ${EntityCount}; i:Inc)
        {
            if !${Entities[${i}](exists)}
                continue

            CurrentDistance:Set[${Entities[${i}].Distance}]

            echo "SDC AccelerationGate: Gate ${i}: ${Entities[${i}].Name} at ${Math.Calc[${CurrentDistance}/1000].Int}km"

            if ${CurrentDistance} < ${ClosestDistance}
            {
                ClosestDistance:Set[${CurrentDistance}]
                ClosestGateID:Set[${Entities[${i}].ID}]
            }
        }

        ; Activate the closest gate
        if ${ClosestGateID} > 0 && ${Entity[${ClosestGateID}](exists)}
        {
            echo "SDC AccelerationGate: ============================================"
            echo "SDC AccelerationGate: ACTIVATING: ${Entity[${ClosestGateID}].Name}"
            echo "SDC AccelerationGate: Distance: ${Math.Calc[${ClosestDistance}/1000].Int}km"
            echo "SDC AccelerationGate: ============================================"

            ; Activate the gate - game will auto-approach if needed
            Entity[${ClosestGateID}]:Activate

            This.LastActivationTime:Set[${LavishScript.RunningTime}]

            echo "SDC AccelerationGate: Gate activation command sent"
        }
        else
        {
            echo "SDC AccelerationGate: ERROR - Could not find valid gate to activate"
        }
    }
}

; ===== GLOBAL EVENT HANDLER =====
; Atom MUST be global (outside objectdef)
; Called when master broadcasts SDC_ActivateGate event

atom(global) SDC_OnActivateGate()
{
    ; Call into the SDC object's gate module
    if ${SDC(exists)} && ${SDC.Gate(exists)}
    {
        SDC.Gate:OnGateActivationReceived
    }
}
