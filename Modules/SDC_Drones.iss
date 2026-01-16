objectdef sdc_drones
{
    variable int LastDroneCount = 0

    method Pulse(int64 _targetID, string _action)
    {
        if !${Me.InSpace}
            return

        variable index:activedrone ActiveDrones
        Me:GetActiveDrones[ActiveDrones]
        
        This.LastDroneCount:Set[${ActiveDrones.Used}]

        ; Combat Logic
        if ${_action.Equal["COMBAT"]} && ${_targetID} > 0
        {
             ; Launch if needed
             if ${ActiveDrones.Used} == 0
             {
                 if ${Me.DronesInBay} > 0
                 {
                     Me:LaunchAllDrones
                     return
                 }
             }
             else
             {
                 ; Check engagement
                 variable int i
                 variable bool needEngage = FALSE
                 
                 for (i:Set[1] ; ${i} <= ${ActiveDrones.Used} ; i:Inc)
                 {
                     ; State 0=Idle, 4=Return. If not fighting (1), usually we want to engage
                     if ${ActiveDrones.Get[${i}].State.ID} == 0
                     {
                         needEngage:Set[TRUE]
                     }
                 }
                 
                 if ${needEngage}
                 {
                     for (i:Set[1] ; ${i} <= ${ActiveDrones.Used} ; i:Inc)
                     {
                         ActiveDrones.Get[${i}]:EngageTarget[${_targetID}]
                     }
                 }
             }
        }
        else
        {
            ; Return logic if IDLE or DOCK
            if ${_action.Equal["IDLE"]} || ${_action.Equal["DOCK"]}
            {
                if ${ActiveDrones.Used} > 0
                {
                     variable bool anyOut = FALSE
                     variable int j
                     for (j:Set[1] ; ${j} <= ${ActiveDrones.Used} ; j:Inc)
                     {
                         if ${ActiveDrones.Get[${j}].State.ID} != 4
                         {
                             anyOut:Set[TRUE]
                         }
                     }
                     
                     if ${anyOut}
                     {
                         Me:ReturnAllDronesToDroneBay
                     }
                }
            }
        }
    }
}
