objectdef sdc_core
{
    variable sdc_relay Relay
    variable sdc_navigation Nav
    variable sdc_combat Combat
    variable sdc_acceleration_gate Gate

    variable bool IsRunning = FALSE

    method Initialize()
    {
        This.Relay:Initialize
        This.Gate:Initialize
        This.IsRunning:Set[TRUE]
    }

    method Shutdown()
    {
        This.Relay:Shutdown
        This.Gate:Shutdown
        This.IsRunning:Set[FALSE]
    }

    method Pulse()
    {
        if !${This.IsRunning}
            return

        variable int64 TargetID = ${This.Relay.TargetID}
        variable string Action = "${This.Relay.Action}"
        variable int64 DestinationSystemID = ${This.Relay.DestinationSystemID}
        variable int64 DestinationEntityID = ${This.Relay.DestinationEntityID}
        variable bool PropModOn = ${This.Relay.PropModOn}

        ; Handle destination updates (must be done before autopilot action)
        ; Use SetDestinationAuto which auto-detects station vs system IDs
        if ${DestinationEntityID} > 0
        {
            ; Entity ID received - likely a station ID (60M+ range)
            This.Nav:SetDestinationAuto[${DestinationEntityID}]
        }
        elseif ${DestinationSystemID} > 0
        {
            ; System ID received - use system destination
            This.Nav:SetDestinationAuto[${DestinationSystemID}]
        }

        ; Handle propmod mirroring (only when not docking/undocking)
        This.Nav:ControlPropMod[${PropModOn}, "${Action}"]
        
        ; Handle navigation actions
        This.Nav:Pulse[${TargetID}, "${Action}"]
        This.Combat:Pulse[${TargetID}, "${Action}"]

        ; Handle acceleration gate following
        This.Gate:Pulse[${TargetID}, "${Action}"]
    }
}
