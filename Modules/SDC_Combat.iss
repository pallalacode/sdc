objectdef sdc_combat
{
    method Pulse(int64 _targetID, string _action)
    {
        if !${Me.InSpace}
            return
            
        if ${_action.Equal["COMBAT"]}
        {
             if ${_targetID} > 0
             {
                 if ${Entity[${_targetID}](exists)}
                 {
                     ; 1. Keep Locked
                     if !${Me.Targeted[${_targetID}]} && !${Me.Targeting[${_targetID}]}
                     {
                         Entity[${_targetID}]:LockTarget
                     }
                     
                     ; 2. Activate Modules if target is locked
                     if ${Me.Targeted[${_targetID}]}
                     {
                         variable int i
                         variable index:module Modules
                         MyShip:GetModules[Modules]
                         
                         for (i:Set[1] ; ${i} <= ${Modules.Used} ; i:Inc)
                         {
                             if !${Modules.Get[${i}].IsActive}
                             {
                                 ; Try activating on target. EVE client filters invalid activations usually,
                                 ; but checking IsAssistance or GroupID is better.
                                 ; For now, activating on hostile target.
                                 Modules.Get[${i}]:Activate[${_targetID}]
                             }
                         }
                     }
                 }
             }
        }
    }
}
