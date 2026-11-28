// PlayLink: references the main engine entry points so the whole engine is
// linked into the app now, and any missing iOS symbol fails the build early.

#include <netinet/in.h>
#include <arpa/inet.h>

#include <chiaki/session.h>
#include <chiaki/regist.h>
#include <chiaki/discovery.h>
#include <chiaki/discoveryservice.h>

int playlink_engine_symbol_count(void)
{
	// volatile stops the optimizer from folding this away and dropping the references.
	const void * volatile symbols[] = {
		(const void *)chiaki_session_init,
		(const void *)chiaki_session_start,
		(const void *)chiaki_session_set_controller_state,
		(const void *)chiaki_regist_start,
		(const void *)chiaki_discovery_init,
		(const void *)chiaki_discovery_wakeup,
		(const void *)chiaki_discovery_service_init,
	};
	int count = 0;
	for(unsigned i = 0; i < sizeof(symbols) / sizeof(symbols[0]); i++)
		if(symbols[i])
			count++;
	return count;
}
