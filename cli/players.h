// The players on this computer and new frames in them: finds them, sets one up (player_setup.h), and lets it show that it works.
#pragma once
#include "action.h"

Json list_players(const Arguments& a, const Run& run);
Json set_up_player(const Arguments& a, const Run& run);
Json restore_player(const Arguments& a, const Run& run);
Json check_player(const Arguments& a, const Run& run);
