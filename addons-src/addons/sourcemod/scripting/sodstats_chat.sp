/**
 * SoD Stats chat output for HL2DM.
 *
 * The 2022 HL2DM port of SoD Stats prints top10 / session / statsme into a
 * SourceMod Panel. HL2DM clients do not render that panel, so only "rank"
 * (which uses PrintToChat) is visible.
 *
 * This companion plugin leaves sodstats.smx untouched. It reads the same
 * SQLite database (storage-local) for totals and tracks the current session
 * from player_death events, then prints everything to chat.
 */

#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <dbi>

Database g_db;

int g_sessionKills[MAXPLAYERS + 1];
int g_sessionDeaths[MAXPLAYERS + 1];
int g_sessionStart[MAXPLAYERS + 1];

public Plugin myinfo =
{
    name = "SoD Stats chat output",
    author = "svklab",
    description = "Prints SoD Stats top10/session/statsme to chat (HL2DM has no panel support)",
    version = "1.0.0",
    url = "https://github.com/svklab/hl2dm-server"
};

public void OnPluginStart()
{
    RegConsoleCmd("sm_top10", CmdTop10, "Show the top 10 players");
    RegConsoleCmd("sm_top", CmdTop10, "Show the top 10 players");
    RegConsoleCmd("sm_session", CmdSession, "Show your session stats");
    RegConsoleCmd("sm_statsme", CmdStatsMe, "Show your total stats");

    HookEvent("player_death", Event_PlayerDeath);

    // Hot-load support: clients already in game have no join timestamp yet.
    for (int i = 1; i <= MaxClients; i++)
    {
        if (IsClientInGame(i) && g_sessionStart[i] == 0)
        {
            g_sessionKills[i] = 0;
            g_sessionDeaths[i] = 0;
            g_sessionStart[i] = GetTime();
        }
    }

    Database.Connect(OnDBConnected, "storage-local");
}

public void OnDBConnected(Database db, const char[] error, any data)
{
    if (db == null)
    {
        LogError("[SoD-Chat] storage-local connection failed: %s", error);
        return;
    }
    g_db = db;
}

public void OnClientPutInServer(int client)
{
    g_sessionKills[client] = 0;
    g_sessionDeaths[client] = 0;
    g_sessionStart[client] = GetTime();
}

public void Event_PlayerDeath(Event event, const char[] name, bool dontBroadcast)
{
    int victim = GetClientOfUserId(event.GetInt("userid"));
    int attacker = GetClientOfUserId(event.GetInt("attacker"));

    if (victim > 0 && victim <= MaxClients)
        g_sessionDeaths[victim]++;

    if (attacker > 0 && attacker <= MaxClients && attacker != victim)
        g_sessionKills[attacker]++;
}

int StartPoints()
{
    // sodstats_chat may load before sodstats, so resolve the cvar lazily.
    ConVar cv = FindConVar("sm_stats_startpoints");
    return cv != null ? cv.IntValue : 0;
}

void Reply(int client, const char[] fmt, any ...)
{
    char buffer[256];
    VFormat(buffer, sizeof(buffer), fmt, 3);

    if (client > 0)
    {
        if (client > MaxClients || !IsClientInGame(client))
            return;
        PrintToChat(client, "%s", buffer);
    }
    else
    {
        PrintToServer("%s", buffer);
    }
}

public Action OnClientSayCommand(int client, const char[] command, const char[] sArgs)
{
    if (client <= 0 || client > MaxClients || !IsClientInGame(client))
        return Plugin_Continue;

    char message[192];
    strcopy(message, sizeof(message), sArgs);
    TrimString(message);
    StripQuotes(message);
    TrimString(message);

    char cmd[64];
    if (message[0] == '!' || message[0] == '/')
        strcopy(cmd, sizeof(cmd), message[1]);
    else
        strcopy(cmd, sizeof(cmd), message);

    if (StrEqual(cmd, "top10", false) || StrEqual(cmd, "top", false) || StrEqual(cmd, "top 10", false))
    {
        ShowTop(client);
        return Plugin_Handled;
    }
    if (StrEqual(cmd, "session", false))
    {
        ShowSession(client);
        return Plugin_Handled;
    }
    if (StrEqual(cmd, "statsme", false))
    {
        ShowStatsMe(client);
        return Plugin_Handled;
    }

    return Plugin_Continue;
}

public Action CmdTop10(int client, int args)
{
    ShowTop(client);
    return Plugin_Handled;
}

public Action CmdSession(int client, int args)
{
    if (client <= 0 || client > MaxClients || !IsClientInGame(client))
    {
        Reply(0, "[SoD] sm_session must be used in game.");
        return Plugin_Handled;
    }
    ShowSession(client);
    return Plugin_Handled;
}

public Action CmdStatsMe(int client, int args)
{
    if (client <= 0 || client > MaxClients || !IsClientInGame(client))
    {
        Reply(0, "[SoD] sm_statsme must be used in game.");
        return Plugin_Handled;
    }
    ShowStatsMe(client);
    return Plugin_Handled;
}

void ShowTop(int client)
{
    if (g_db == null)
    {
        Reply(client, "[SoD] Stats database is not ready yet.");
        return;
    }

    g_db.Query(SQL_TopResult,
               "SELECT name, score, kills, deaths FROM players ORDER BY score DESC LIMIT 10",
               client);
}

public void SQL_TopResult(Database db, DBResultSet results, const char[] error, any data)
{
    int client = data;

    if (results == null)
    {
        Reply(client, "[SoD] DB error: %s", error);
        return;
    }

    int rows = 0;
    char name[128];
    char line[220];

    while (results.FetchRow())
    {
        rows++;
        results.FetchString(0, name, sizeof(name));

        int score = results.FetchInt(1);
        int kills = results.FetchInt(2);
        int deaths = results.FetchInt(3);
        float kd = deaths > 0 ? float(kills) / float(deaths) : float(kills);

        Format(line, sizeof(line), "%d. %s - %.2f KD - %d points",
               rows, name, kd, score + StartPoints());
        Reply(client, "%s", line);
    }

    if (rows == 0)
        Reply(client, "[SoD] No stats recorded yet.");
}

void ShowSession(int client)
{
    int kills = g_sessionKills[client];
    int deaths = g_sessionDeaths[client];
    float kd = deaths > 0 ? float(kills) / float(deaths) : float(kills);
    int played = GetTime() - g_sessionStart[client];
    if (played < 0)
        played = 0;

    Reply(client, "[SoD] Session for %N:", client);
    Reply(client, "Kills/Deaths: %d/%d (%.2f KD)", kills, deaths, kd);
    Reply(client, "Time: %dd %dh %dm", played / 86400, (played % 86400) / 3600, (played % 3600) / 60);
}

void ShowStatsMe(int client)
{
    if (g_db == null)
    {
        Reply(client, "[SoD] Stats database is not ready yet.");
        return;
    }

    char steamid[64];
    if (!GetClientAuthId(client, AuthId_Steam2, steamid, sizeof(steamid)))
    {
        Reply(client, "[SoD] Cannot read your SteamID.");
        return;
    }

    char escaped[128];
    g_db.Escape(steamid, escaped, sizeof(escaped));

    char query[320];
    Format(query, sizeof(query),
           "SELECT name, score, kills, deaths, shots, hits, headshots, time_played FROM players WHERE steamid = '%s'",
           escaped);

    g_db.Query(SQL_StatsMeResult, query, client);
}

public void SQL_StatsMeResult(Database db, DBResultSet results, const char[] error, any data)
{
    int client = data;

    if (results == null)
    {
        Reply(client, "[SoD] DB error: %s", error);
        return;
    }

    if (!results.FetchRow())
    {
        Reply(client, "[SoD] No stats recorded yet.");
        return;
    }

    char name[128];
    results.FetchString(0, name, sizeof(name));

    int score = results.FetchInt(1);
    int kills = results.FetchInt(2);
    int deaths = results.FetchInt(3);
    int shots = results.FetchInt(4);
    int hits = results.FetchInt(5);
    int headshots = results.FetchInt(6);
    int played = results.FetchInt(7);
    float kd = deaths > 0 ? float(kills) / float(deaths) : float(kills);

    Reply(client, "[SoD] Total stats for %s:", name);
    Reply(client, "Score: %d", score + StartPoints());
    Reply(client, "Kills/Deaths: %d/%d (%.2f KD)", kills, deaths, kd);

    if (headshots > 0 && kills > 0)
        Reply(client, "Headshots: %d (%d%%)", headshots, 100 * headshots / kills);

    if (shots > 0)
        Reply(client, "Hits/Shots: %d/%d (%.2f%%)", hits, shots, 100.0 * float(hits) / float(shots));

    Reply(client, "Time: %dd %dh %dm", played / 86400, (played % 86400) / 3600, (played % 3600) / 60);
}
