------------------------------------------------------------------------------
--	FILE:	BBS_AssignStartingPlot.lua    -- 2.2.0
--	AUTHOR:  Talasta, Keride, Vodairo
--	PURPOSE: Custom Spawn Placement Script
------------------------------------------------------------------------------
--	Copyright (c) 2014 Firaxis Games, Inc. All rights reserved.
------------------------------------------------------------------------------
include("MapEnums");
include("MapUtilities");
include("FeatureGenerator");
include("TerrainGenerator");
include("NaturalWonderGenerator");
include("ResourceGenerator");
include("AssignStartingPlots");
include "BBM_MapUtils";
include "BBM_SpawnBalancing";
include "BBM_CivilizationAssign";

local BBS_VERSION = "2.2.0"

--------------------------------------------------------------------------------
-- constant definition  --------------------------------------------------------
--------------------------------------------------------------------------------
-- Special civilisations types
BBS_LEADER_TYPE_SPECTATOR = "LEADER_SPECTATOR"

-- Malus applied per civilisation that had to fall back on technical valid tiles
-- because no bias-preferred tile was available. Applies to every game mode.
BBM_FALLBACK_MALUS = 20

--------------------------------------------------------------------------------
--  Init metatable -------------------------------------------------------------
--------------------------------------------------------------------------------
BBM_AssignStartingPlots = {};
local BBM_HexMap = {};
local BBM_Civilisations = {};
local BBM_Teams = {};
BBM_PlayerNumber = 0;
------------------------------------------------------------------------------
function ___Debug(...)
    print(...);
end

------------------------------------------------------------- BBS ----------------------------
function BBM_AssignStartingPlots.Create(args)
    bbm_game_config = {
        BBM_Team_Spawn = MapConfiguration.GetValue("BBM_Team_Spawn"),
        BBM_MAP_SCRIPT = MapConfiguration.GetValue("MAP_SCRIPT"),
        BBM_MAP_SIZE = Map.GetMapSize(),
        BBM_GAME_SYNC_SEED = GameConfiguration.GetValue("GAME_SYNC_RANDOM_SEED"),
        BBM_MULTIPLAYER_GAME = GameConfiguration.IsAnyMultiplayer(),
        BBM_GAME_SEED = MapConfiguration.GetValue("RANDOM_SEED"),
        BBM_BASE_TEMPERATURE = MapConfiguration.GetValue("temperature"),
        BBM_BOOL_TEMPERATURE = GameConfiguration.GetValue("BBStemp"),
        BBM_RAINFALL = MapConfiguration.GetValue("rainfall"),
        BBM_WORLD_AGE = MapConfiguration.GetValue("world_age"),
        BBM_RIDGE = MapConfiguration.GetValue("BBSRidge"),
        BBM_SEA_LEVEL = MapConfiguration.GetValue("sea_level"),
        BBM_STRATEGIC_RESOURCES = MapConfiguration.GetValue("BBSStratRes"),
        BBM_BASE_RESOURCES = MapConfiguration.GetValue("resources"),
        BBM_START = MapConfiguration.GetValue("start"),
        BBM_MIN_ATTEMPTS = MapConfiguration.GetValue("BBMMinAttempts"),
        BBM_MIN_DISTANCE = MapConfiguration.GetValue("BBMMinDistance")
    }

    instance = {
        __InitStartingData      = BBM_AssignStartingPlots.__InitStartingData,
        __FindBias              = BBM_AssignStartingPlots.__FindBias,
        __ComputeBiasScore      = BBM_AssignStartingPlots.__ComputeBiasScore,
        __GetTerrainIndex       = BBM_AssignStartingPlots.__GetTerrainIndex,
        __GetFeatureIndex       = BBM_AssignStartingPlots.__GetFeatureIndex,
        __GetResourceIndex      = BBM_AssignStartingPlots.__GetResourceIndex,
        __PlaceMajorCivs        = BBM_AssignStartingPlots.__PlaceMajorCivs,
        __ResetMajorsSpawns     = BBM_AssignStartingPlots.__ResetMajorsSpawns,
    }
    print("-----------------------")
    print("Starting BBM Placement",  os.date("%c"))
    print("-----------------------")
    -- Get Bias all
    bbs_negative_bias = {}
    bbs_custom_bias = {}
    -- Custom negative bias located in StartBiasNegatives table
    local ret = DB.Query("SELECT * from StartBiasNegatives");
    for key, value in pairs(ret) do
        if value.CivilizationType ~= nil then
            _Debug("StartBiasNegatives", value.CivilizationType, value.TerrainType,  value.FeatureType, value.Tier, value.Extra);
            table.insert(bbs_negative_bias, {
                CivilizationType = value.CivilizationType,
                TerrainType = value.TerrainType,
                FeatureType = value.FeatureType,
                Tier = value.Tier,
                Extra = value.Extra
            });
        end
    end

    -- Custom bias located in StartBiasNegatives table
    local ret = DB.Query("SELECT * from StartBiasCustom");
    for key, value in pairs(ret) do
        if value.CivilizationType ~= nil then
            _Debug("StartBiasCustom", value.CivilizationType, value.CustomPlacement);
            table.insert(bbs_custom_bias, {
                CivilizationType = value.CivilizationType,
                CustomPlacement = value.CustomPlacement
            });
        end
    end

    -- Get Players data
    local civilisationsIDs = PlayerManager.GetAliveMajorIDs();
    local playerIndex = 1;
    for i = 1, PlayerManager.GetAliveMajorsCount() do
        local player = Players[civilisationsIDs[i]];
        local leader = PlayerConfigurations[civilisationsIDs[i]]:GetLeaderTypeName();
        local name = PlayerConfigurations[civilisationsIDs[i]]:GetCivilizationTypeName();
        local team = Players[civilisationsIDs[i]]:GetTeam();
        local newCivilization = CivilizationAssignSpawn.new(player, leader, name, team, playerIndex)
        if leader ~= BBS_LEADER_TYPE_SPECTATOR then
            playerIndex = playerIndex + 1;
            BBM_Teams[team] = BBM_Teams[team] or {}
            _Debug("IsTeamerConfig - Added in team ", team)
            table.insert(BBM_Teams[team], newCivilization)
            BBM_PlayerNumber = BBM_PlayerNumber + 1;
        end
        _Debug("Leader added ", i, player, leader, name, team)
        table.insert(BBM_Civilisations, newCivilization);
    end
    -- Close teams: each player of a team knows all its teammates (any team size >= 2)
    for _, members in pairs(BBM_Teams) do
        if #members >= 2 then
            for _, civ in ipairs(members) do
                civ.TeamMates = members;
                civ.TeamSize = #members;
            end
        end
    end

    -- Get City States data
    local BBS_Citystates = {}
    local citystatesIDs = PlayerManager.GetAliveMinorIDs();

    for i = 1, PlayerManager.GetAliveMinorsCount() do
        local player = Players[citystatesIDs[i]];
        local leader = PlayerConfigurations[citystatesIDs[i]]:GetLeaderTypeName();
        local name = PlayerConfigurations[citystatesIDs[i]]:GetCivilizationTypeName();
        local newCS = CivilizationAssignSpawn.new(player, leader, name, nil)

        table.insert(BBS_Citystates, newCS);
    end

    -- Adjust min distance in function of player number
    -- Count number of real players in the game
    total_players = 0
    for i = 1, PlayerManager.GetAliveMajorsCount() do
        player = PlayerConfigurations[civilisationsIDs[i]]
        if (player:GetLeaderTypeName() ~= BBS_LEADER_TYPE_SPECTATOR and player:GetHandicapTypeID() ~= 2021024770) then
            total_players = total_players + 1
        end
    end

    GlobalNumberOfRegions = total_players + PlayerManager.GetAliveMinorsCount();

    if MapConfiguration.GetValue("BBM_Team_Spawn") ~= nil then
        Teamers_Config = MapConfiguration.GetValue("BBM_Team_Spawn")
    end

    instance:__InitStartingData()

    if Contains(MapScripts, bbm_game_config.BBM_MAP_SCRIPT) == false then
        print("Map is not supported by BBM ' Firaxis placement will be used");
        Game:SetProperty("BBM_SUPPORTEDMAP", false)
        CallFiraxisPlacement(args);
        return instance;
    else
        Game:SetProperty("BBM_SUPPORTEDMAP", true)
        print("Map is supported by BBM");
    end

    -- Set game properties
    Game:SetProperty("BBM_MAJOR_DISTANCE", BBM_HexMap.minimumDistanceMajorToMajorCivs);

    print("Start Assign Score Centroid",  os.date("%c"))

    local isTeamer = Is1v1OrTeamerConfig();

    -- Define scores for centroids and place 
    local team1Index = 0;
    local team2Index = 0;
    local firstTeamNumber = nil;
    for _, civ in pairs(BBM_Civilisations) do
        -- On RTS East vs West mod, define position by index (spectator excluded) pp
        -- With odd number teams, the additionnal player will be in sim position
        _Debug("BBM_Teams[civ.CivilizationTeam] = ", civ.CivilizationTeam, BBM_Teams[civ.CivilizationTeam])
        if civ.CivilizationLeader ~= BBS_LEADER_TYPE_SPECTATOR then
            local playerTeamIndex;
            if firstTeamNumber == nil then
                firstTeamNumber = civ.CivilizationTeam
            end
            if civ.CivilizationTeam == firstTeamNumber then
                team1Index = team1Index + 1;
                playerTeamIndex = team1Index;
            else
                team2Index = team2Index + 1;
                playerTeamIndex = team2Index;
            end
            local teamSize = #BBM_Teams[civ.CivilizationTeam] or 1    
            
            if BBM_HexMap.TeamerConfig == TeamerConfigEastVsWest then
                civ.TeamerSim = playerTeamIndex <= teamSize / 2 + teamSize % 2;
                civ.TeamerWar = playerTeamIndex > teamSize / 2 + teamSize % 2;
            end  
        end
        civ:CalculateTotalScores(BBM_HexMap);
    end

    print("End Assign Score Centroid",  os.date("%c"))

    print("Start Assign spawn order",  os.date("%c"))
    -- Define spawn order 
    -- Comparing first the number of valid tiles, placing first 
    for _, civ in pairs(BBM_Civilisations) do
        _Debug(tostring(civ.CivilizationLeader).." - ScoreTotal = "..tostring(civ.TotalMapScore).." -  Valid tiles = "..tostring(civ.TotalValidTiles))
    end

    table.sort(BBM_Civilisations,
            function(a, b)
                if a.TotalValidTiles == b.TotalValidTiles then
                    if a.TotalMapScore == b.TotalMapScore then
                        return a.RandomPlaceIdOrder < b.RandomPlaceIdOrder;
                    else
                        return a.TotalMapScore < b.TotalMapScore
                    end
                else
                    -- less score = more constraints for bias respect
                    return a.TotalValidTiles < b.TotalValidTiles
                end
            end)

    for _, civ in pairs(BBM_Civilisations) do
        _Debug(tostring(civ.CivilizationLeader).." - ScoreTotal = "..tostring(civ.TotalMapScore).." -  Valid tiles = "..tostring(civ.TotalValidTiles))
    end

    -- Recursive call 
    local BBS_AssignTries = 0;
    local BBS_Success = false;
    local TriesMajorSpawnableLeft = {};
    while BBS_Success == false and BBS_AssignTries < bbm_game_config.BBM_MIN_ATTEMPTS do
        BBS_AssignTries = BBS_AssignTries + 1;
        -- Place all civs and fill BBM_HexMap.tempMajorSpawns
        local placementOK = instance:__PlaceMajorCivs(BBM_Civilisations, BBM_HexMap, BBS_AssignTries);
        -- Determine how many spawnable tiles left
        local countMajorSpawnableLeft = BBM_HexMap:GetNumberMajorSpawnable(true);
        TriesMajorSpawnableLeft[BBS_AssignTries] = countMajorSpawnableLeft;
       
        instance:__ResetMajorsSpawns(BBM_Civilisations, BBM_HexMap);
        if placementOK == false then
            --instance:__ResetMajorsSpawns(BBM_Civilisations, BBM_HexMap);
            BBM_HexMap.tempMajorSpawns[BBS_AssignTries] = {};
            print("Failed try number "..tostring(BBS_AssignTries))
        else
            print("BBS_Success on try "..tostring(BBS_AssignTries),  os.date("%c"))
        end
    end
    local maxMeanScore = 0;
    local globalMinScore = 0;
    local maxMeanScoreIndex = 0
    local globalMajorSpawnableScore = 0;
    for index, c in pairs(BBM_HexMap.tempMajorSpawns) do
        local list = BBM_HexMap.tempMajorSpawns[index]
        local majorSpawnableScore = TriesMajorSpawnableLeft[index]
        local minLocalScore = 9999;
        local maxLocalScore = 0;
        local minDiffScore = 0;
        local meanScore = 0
        if #list > 0 then
            local totalScore = 0
            local fallbackCount = 0
            for _, civscore in pairs(list) do
                totalScore = totalScore + civscore.Score;
                if civscore.Fallback then
                    fallbackCount = fallbackCount + 1;
                end
                if civscore.Score < minLocalScore then
                    minLocalScore = civscore.Score;
                end
                if civscore.Score > maxLocalScore then
                    maxLocalScore = civscore.Score;
                end
            end

            _Debug("majorSpawnableScore = ", majorSpawnableScore);

            meanScore = totalScore / #list
            if isTeamer and BBM_HexMap:IsTeamerValidContinentPlacement(index) == false then
                print("Malus try score because all team spawns in a single continent")
                meanScore = meanScore - 20;
            end
            if fallbackCount > 0 then
                print("Malus try score because "..tostring(fallbackCount).." civ(s) used fallback spawns")
                meanScore = meanScore - BBM_FALLBACK_MALUS * fallbackCount;
            end

            minDiffScore = maxLocalScore - minLocalScore
            -- Take the highest minimum score, if equals, highest mean
            if (minLocalScore > globalMinScore) or (meanScore > maxMeanScore and minLocalScore >= globalMinScore) then
                BBS_Success = true;
                --globalMinDiffScore = minDiffScore;
                maxMeanScore = meanScore;
                globalMinScore = minLocalScore;
                globalMajorSpawnableScore = majorSpawnableScore;
                maxMeanScoreIndex = index;
            end
        end
        print("Assign mean score for try "..tostring(index).." = "..meanScore.." with minimum score of "..tostring(minLocalScore).." and maximum of "..tostring(maxLocalScore))
    end

    print("End Assign spawn order",  os.date("%c"))
    print("BBS_AssignTries = "..tostring(BBS_AssignTries).." - BBS_Success = "..tostring(BBS_Success))
    if BBS_Success then
        print("Selected try max score = "..tostring(maxMeanScoreIndex))
        if isTeamer then
            Game:SetProperty("BBS_TEAMERCONTINENTCHECK", BBM_HexMap:IsTeamerValidContinentPlacement(maxMeanScoreIndex))
        end
        for _, c in pairs(BBM_HexMap.tempMajorSpawns[maxMeanScoreIndex]) do
            _Debug("tempMajorSpawns AssignMajorCivSpawn for "..c.Civ.CivilizationLeader.." "..c.Spawn:PrintXY())
            c.Civ:AssignMajorCivSpawn(BBM_HexMap, c.Spawn);
        end
         -- Firaxis methods for attribution of spawns 
        for j, civ in pairs(BBM_Civilisations) do
            if civ.CivilizationLeader ~= BBS_LEADER_TYPE_SPECTATOR then
                civ.Player:SetStartingPlot(civ.StartingHex.Plot)
                table.insert(BBM_HexMap.majorSpawns, civ.StartingHex);
                local bW, nbW = civ.StartingHex:HasSpawnEnoughWalkableTiles()
                _Debug(civ.CivilizationLeader.." spawn = "..tostring(civ.StartingHex:PrintXY()).." - HasWalkableRequirements = "..tostring(bW).." "..tostring(nbW));
            else
                local hex0 = BBM_HexMap:GetHexInMap(j, 0);
                civ.Player:SetStartingPlot(hex0.Plot)
            end
        end
        -- Measure minimum distance
        local closestDist = 9999
        for _, hex in ipairs(BBM_HexMap.majorSpawns) do
            local localClosestDist = hex:DistanceToClosest(BBM_HexMap, BBM_HexMap.majorSpawns)
            if localClosestDist < closestDist then
                closestDist = localClosestDist;
            end
        end
        Game:SetProperty("BBM_ACTUALMINDIST", closestDist)
        _Debug("BBM_ACTUALMINDIST = ", closestDist)
        _Debug("BBM_ACTUALMINDIST GameProperty = ", Game:GetProperty("BBM_ACTUALMINDIST"))
        print("Start BalanceMap",  os.date("%c"))
        BalanceMap(BBM_HexMap);

        print("Start InitSpawnBalancing",  os.date("%c"))
        local allSpawnBalancing = {}
        for _, civ in pairs(BBM_Civilisations) do
            if civ.CivilizationLeader ~= BBS_LEADER_TYPE_SPECTATOR then
                local spawn = InitSpawnBalancing(BBM_HexMap, civ);
                table.insert(allSpawnBalancing, spawn);
            end
        end
        printAllStartYields(BBM_HexMap);
        BalanceAllCivYields(allSpawnBalancing)
        print("End InitSpawnBalancing",  os.date("%c"))
        
        -- Check if we're using one of the maps that should use quadrant distribution
        local useQuadrantDistribution = (
            bbm_game_config.BBM_MAP_SCRIPT == MapScripts.MAP_PANGAEA_ULTIMA or
            bbm_game_config.BBM_MAP_SCRIPT == MapScripts.MAP_HIGHLANDS or
            bbm_game_config.BBM_MAP_SCRIPT == MapScripts.MAP_RICH_HIGHLANDS or
            bbm_game_config.BBM_MAP_SCRIPT == MapScripts.MAP_RICH_RIVERLANDS or
            bbm_game_config.BBM_MAP_SCRIPT == MapScripts.MAP_MESOPOTAMIA or
            bbm_game_config.BBM_MAP_SCRIPT == MapScripts.MAP_LAKES
        )
        
        -- Place city states
        if useQuadrantDistribution then
            _Debug("Using quadrant distribution for city states on " .. bbm_game_config.BBM_MAP_SCRIPT)
            -- Distribute city states across quadrants
            DistributeCityStatesAcrossRegions(BBM_HexMap, BBS_Citystates)
        else
            _Debug("Using standard random placement for city states")
            -- randomly place cs in free space (original method)
            for i, cs in pairs(BBS_Citystates) do
                local foundSpawn = false
                local validspawnsleft = BBM_HexMap:GetAnyMinorSpawnablesTiles()
                while foundSpawn == false do
                    local rng = TerrainBuilder.GetRandomNumber(#validspawnsleft - 1, "Random valid spawns");
                    local testedHex = validspawnsleft[rng+1]
                    if testedHex.IsCivStartingPlot == false then
                        foundSpawn = true;
                        cs:AssignMinorCivSpawn(BBM_HexMap, testedHex)
                        cs.Player:SetStartingPlot(cs.StartingHex.Plot)
                        _Debug("CS "..tostring(i).." - "..tostring(cs.CivilizationName).." spawn = "..tostring(cs.StartingHex:PrintXY()))
                    end
                end
            end
        end
        
        Game:SetProperty("BBM_RESPAWN", true)
        print("End Assign Centroid",  os.date("%c"))
    else
        print("BBM: To Many Attempts Failed - Go to Firaxis Placement")
        CallFiraxisPlacement(args);
    end   
    
    -- EXPERIMENTAL: luxury floor guarantee (runs after start assignment, before returning)
    if MapConfiguration.GetValue("BBMLuxExp1") == true then
        BoostLuxuryFloor();
    end

    print("-----------------------")
    print("Ending BBM Placement",  os.date("%c"))
    print("-----------------------")
    return instance
end

BBS_resources_count = {};

-- Check bias in cluster
-- Check closest water tile from center of cluster
-- Exclude distance to player

-- 1: Min distance between civilisations
-- 2: Spawn bias
-- 3: Fresh water settle
function BBM_AssignStartingPlots:__InitStartingData()
    _Debug("Start parsing map",  os.date("%c"))
    -- Datas stored in HexMap object
    local width, height = Map.GetGridSize();
    BBM_HexMap = HexMap.new(width, height, bbm_game_config.BBM_MAP_SCRIPT);

    --BBM_HexMap:PrintHexSpawnableMap();
    BBM_HexMap:PrintHexPeninsuleMap();

    BBM_HexMap:RunKmeans(GlobalNumberOfRegions, 30);
    BBM_HexMap:PrintHexMap();
    for _, c in pairs(BBM_HexMap.centroidsArray) do
        c:ComputeCentroidScore();
    end
    -- TEMP get hexes from a region (same centroid)
    -- TEMP count % of hills in a region
    for index, centroid in ipairs(BBM_HexMap.centroidsArray) do
        if centroid.HexCluster ~= nil and #centroid.HexCluster > 0 then 
            local count = centroid:GetHillsInCluster();
            local hillPercent = (count / #centroid.HexCluster) * 100
            _Debug("Number of hill in centroid "..tostring(index).." = "..tostring(count).." for a total of "..tostring(#centroid.HexCluster).." tiles (="..tostring(hillPercent).."%)")
            local luxCount, bonusCount, strategicsCount = centroid:GetTotalResourcesCountInCluster();
            _Debug("Number of lux resource in centroid "..tostring(index).." = "..tostring(luxCount))
            _Debug("Number of bonus resource in centroid "..tostring(index).." = "..tostring(bonusCount))
            _Debug("Number of strat resource in centroid "..tostring(index).." = "..tostring(strategicsCount))
        end
    end
    -- Count % of hills on the land map
    local countHills, _ = BBM_HexMap:LookForHills();
    local countLandTiles, _ = BBM_HexMap:GetLandHexList();
    _Debug("totalLandPlots = "..tostring(countLandTiles))
    _Debug("totalHillPlots = "..tostring(countHills))
    _Debug("totalCostal = "..tostring(#BBM_HexMap.mapCostal))
    local hillpercent = (countHills / countLandTiles) * 100
    _Debug("Hill% = "..tostring(hillpercent).." %")
    _Debug("Done parsing map",  os.date("%c"))
end

function BBM_AssignStartingPlots:__PlaceMajorCivs(civs, BBM_HexMap, index) 
-- TODO : manage cases when unable to place a civ => rollback and try again
    BBM_HexMap.tempMajorSpawns[index] = {};
    if BBM_HexMap.TeamerConfig == TeamerConfigCloseTeams then
        civs = GetCloseTeamPlacementOrder(civs);
    end
    
    for ind, civ in ipairs(civs) do
        if civ.CivilizationLeader ~= BBS_LEADER_TYPE_SPECTATOR then
            local placed, spawnHex, score = civ:AssignSpawnByCentroid(BBM_HexMap);
            if placed == false then
                print("Failed to place civ "..tostring(civ.CivilizationLeader))
                return false;
            end
            table.insert(BBM_HexMap.tempMajorSpawns[index], {Civ = civ, Spawn = spawnHex, Score = score, Fallback = civ.FallbackUsed});
            if BBM_HexMap.TeamerConfig == TeamerConfigEastVsWest then
                BBM_HexMap.RTSContinentSetup = BBM_HexMap.RTSContinentSetup or {}
                BBM_HexMap.RTSContinentSetup[civ.CivilizationTeam] = spawnHex.IslandId;
                if spawnHex:GetX() > BBM_HexMap.MiddleX then
                    civ.TeamerSide = EastTeam;
                else
                    civ.TeamerSide = WestTeam;
                end
                for team, _ in pairs(BBM_Teams) do
                    for _, teamCiv in pairs(BBM_Teams[team]) do
                        if teamCiv.TeamerSide == "" then
                            if civ.CivilizationTeam == teamCiv.CivilizationTeam then
                                _Debug("Going through same team civ ", teamCiv.CivilizationLeader, teamCiv.CivilizationTeam, civ.TeamerSide);
                                teamCiv.TeamerSide = civ.TeamerSide;
                                teamCiv.TeamerContinentId = spawnHex.IslandId;
                            else
                                _Debug("Other side for opposing team ", teamCiv.CivilizationLeader, teamCiv.CivilizationTeam, civ.TeamerSide);
                                teamCiv.TeamerSide = getRTSOtherSide(civ.TeamerSide);
                            end
                        end
                    end
                end
                
            end
            _Debug("Civ ", ind, " in team ", civ.CivilizationTeam, " - Continent ID = ", spawnHex.IdContinent)
        end
    end
    return true;
end

-- teamerSide = EastTeam or WestTeam global var
function getRTSOtherSide(teamerSide)
    if teamerSide == EastTeam then
        return WestTeam;
    elseif teamerSide == WestTeam then
        return EastTeam;
    end
end

function BBM_AssignStartingPlots:__ResetMajorsSpawns(civs, BBM_HexMap)
    BBM_HexMap.majorSpawns = {};
    BBM_HexMap:ResetSpawnableHex();
    -- Close teams: the widened radius is shared per team and must not leak between attempts
    BBM_HexMap.CloseTeamWindow = {};
    for _, civ in pairs(civs) do
        if civ.AttributedCentroid ~= nil then
            civ.AttributedCentroid.PlacedCiv = false;
            civ.TeamerSide = "";
        end
        civ.AttributedCentroid = nil;
        civ.StartingHex = {};
        civ.TeamFilter = nil;
        civ.FallbackUsed = false;
    end
end

-- 1v1 or 2 teams 
-- Fixed index is used here in case team number is not the usual 1 and 2
function Is1v1OrTeamerConfig()
    local teamCount = 0
    local team1Size = 0
    local team2Size = 0
    local fixedIndex = 1
    for team, _ in pairs(BBM_Teams) do
        teamCount = teamCount + 1;
        if fixedIndex == 1 then
            team1Size = #BBM_Teams[team]
        elseif fixedIndex == 2 then
            team2Size = #BBM_Teams[team]
        end
        fixedIndex = fixedIndex + 1;
    end
    local isTeamerConfig = teamCount == 2 and team1Size == team2Size;
    _Debug("IsTeamerConfig : ", teamCount, team1Size, team2Size, isTeamerConfig);
    return isTeamerConfig;
end

-- Close teams: keep the BBM order (most constrained civs first) and place every team member
-- right after the first member of its team. Members are ordered by increasing number of valid
-- bias tiles, random tie-break, so the most constrained teammate becomes the anchor.
function GetCloseTeamPlacementOrder(civs)
    local order = {};
    local done = {};
    for _, civ in ipairs(civs) do
        if done[civ] == nil then
            local teamMembers = {};
            if civ.TeamMates ~= nil then
                for _, mate in ipairs(civ.TeamMates) do
                    if done[mate] == nil then
                        table.insert(teamMembers, mate);
                    end
                end
            else
                table.insert(teamMembers, civ);
            end
            table.sort(teamMembers, function(a, b)
                if a.TotalValidTiles == b.TotalValidTiles then
                    return a.RandomPlaceIdOrder < b.RandomPlaceIdOrder;
                end
                return a.TotalValidTiles < b.TotalValidTiles;
            end);
            for _, mate in ipairs(teamMembers) do
                table.insert(order, mate);
                done[mate] = true;
            end
        end
    end
    return order;
end

-- Call default fixaris placement script
function CallFiraxisPlacement(args)
    Game:SetProperty("BBM_RESPAWN", false)
    local argSPlot = AssignStartingPlots.Create(args)
end

-- ---------------------------------------------------------------------------
--  Deterministic RNG helper
-- ---------------------------------------------------------------------------
function BBM_SafeRand(max, context)
    -- Returns 1..max using the Civ-synchronized RNG
    return TerrainBuilder.GetRandomNumber(max, context or "BBM Default") + 1
end


-- ---------------------------------------------------------------------------
--  Deterministic City-State placement across regions
-- ---------------------------------------------------------------------------
function DistributeCityStatesAcrossRegions(BBM_HexMap, cityStates)
    BBM_HexMap.minimumDistanceMinorToMinorCivs = 10;
    local g_iW, g_iH = Map.GetGridSize()
    
    -- Get valid spawn tiles
    local validTiles = BBM_HexMap:GetAnyMinorSpawnablesTiles()
    local regionTiles = {{}, {}, {}, {}}
    
    -- Sort tiles into regions
    for _, tile in ipairs(validTiles) do
        if not tile.IsCivStartingPlot then
            if tile.quadrant == Quadrant_NW then
                table.insert(regionTiles[1], tile)
            elseif tile.quadrant == Quadrant_NE then
                table.insert(regionTiles[2], tile)
            elseif tile.quadrant == Quadrant_SE then
                table.insert(regionTiles[3], tile)
            elseif tile.quadrant == Quadrant_SW then
                table.insert(regionTiles[4], tile)
            end
        end
    end
    
    -- Track CS placements per region
    local csPerRegion = {0, 0, 0, 0}
    
    -- Function to get the next best region for placement
    local function getNextRegion()
        local bestRegion = {}
        local lowestCount = 999
        for i = 1, 4 do
            if #regionTiles[i] > 0 and csPerRegion[i] <= lowestCount then
                if csPerRegion[i] < lowestCount then
                    lowestCount = csPerRegion[i]
                    bestRegion = {}  
                end
                table.insert(bestRegion, i)  
            end
        end
        return bestRegion[BBM_SafeRand(#bestRegion, "BBM CS Region Select")]
    end
    
    -- Place city states
    for i, cs in ipairs(cityStates) do
        local foundSpawn = false
        local attemptCount = 0
        local maxAttempts = 3
        
        while not foundSpawn and attemptCount < maxAttempts do
            attemptCount = attemptCount + 1
            local regionIndex = getNextRegion()
            local regionTileList = regionTiles[regionIndex]
            
            local validTilesInRegion = {}
            for _, tile in ipairs(regionTileList) do
                if tile.IsMinorSpawnable then
                    table.insert(validTilesInRegion, tile)
                end
            end
            
            if #validTilesInRegion > 0 then
                -- Use BBM_SafeRand for synchronized random selection
                local pick = BBM_SafeRand(#validTilesInRegion, "BBM CS Tile Select")
                local testedHex = validTilesInRegion[pick]
                cs:AssignMinorCivSpawn(BBM_HexMap, testedHex)
                cs.Player:SetStartingPlot(cs.StartingHex.Plot)
                csPerRegion[regionIndex] = csPerRegion[regionIndex] + 1
                foundSpawn = true
                
                _Debug("CS " .. tostring(i) .. " - " .. tostring(cs.CivilizationName) .. 
                      " placed in quadrant " .. regionIndex .. 
                      " at " .. tostring(cs.StartingHex:PrintXY()))
            end
        end
        
        -- Fallback placement if needed
        if not foundSpawn then
            _Debug("Using fallback placement for CS " .. tostring(i))
            local allRemaining = {}
            for r = 1, 4 do
                for _, tile in ipairs(regionTiles[r]) do
                    if tile.IsMinorSpawnable then
                        table.insert(allRemaining, {tile = tile, region = r})
                    end
                end
            end
            
            if #allRemaining > 0 then
                local pick = BBM_SafeRand(#allRemaining, "BBM CS Fallback Select")
                local selection = allRemaining[pick]
                cs:AssignMinorCivSpawn(BBM_HexMap, selection.tile)
                cs.Player:SetStartingPlot(cs.StartingHex.Plot)
                csPerRegion[selection.region] = csPerRegion[selection.region] + 1
            else
                _Debug("ERROR: Could not place city-state " .. tostring(cs.CivilizationName))
            end
        end
    end
end