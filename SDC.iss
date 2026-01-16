#include Modules/SDC_Relay.iss
#include Modules/SDC_Navigation.iss
#include Modules/SDC_Combat.iss
#include Modules/SDC_AccelerationGate.iss
#include Modules/SDC_Core.iss

; Global SDC Object
variable(global) sdc_core SDC

function main()
{
    echo "SDC Slave: Starting..."
    
    SDC:Initialize
    
    while 1
    {
        SDC:Pulse
        waitframe
    }
}

function atexit()
{
    echo "SDC Slave: Shutting down..."
    SDC:Shutdown
}
