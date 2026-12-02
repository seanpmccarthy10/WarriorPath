-- WarriorPath: auto accept and auto turn-in. Quests with a choice of rewards wait for you to pick.
-- Hold Shift while opening an NPC to pause all automation for that NPC.
local _, WP = ...
local AQ = {}
WP.AutoQuest = AQ

local function paused() return IsShiftKeyDown() end

---------------------------------------------------------------------------
-- Accept / turn in
---------------------------------------------------------------------------
WP.On("QUEST_DETAIL", function()
  if paused() or not WP.Opt("autoAccept") then return end
  if QuestGetAutoAccept and QuestGetAutoAccept() then
    if AcknowledgeAutoAcceptQuest then AcknowledgeAutoAcceptQuest() end
    return
  end
  AcceptQuest()
end)

WP.On("QUEST_ACCEPT_CONFIRM", function() -- party member started an escort/shared quest
  if paused() or not WP.Opt("autoAccept") then return end
  if ConfirmAcceptQuest then ConfirmAcceptQuest() end
end)

WP.On("QUEST_PROGRESS", function()
  if paused() or not WP.Opt("autoTurnIn") then return end
  if not IsQuestCompletable() then return end
  if GetQuestMoneyToGet and GetQuestMoneyToGet() > 0 then return end -- never spend gold for you
  CompleteQuest()
end)

WP.On("QUEST_COMPLETE", function()
  if paused() or not WP.Opt("autoTurnIn") then return end
  local n = GetNumQuestChoices() or 0
  if n <= 1 then GetQuestReward(n) end -- with a choice of rewards, you pick
end)

WP.On("GOSSIP_SHOW", function()
  if paused() or not C_GossipInfo then return end
  if WP.Opt("autoTurnIn") then
    for _, q in ipairs(C_GossipInfo.GetActiveQuests() or {}) do
      if q.isComplete and q.questID then C_GossipInfo.SelectActiveQuest(q.questID) return end
    end
  end
  if WP.Opt("autoAccept") then
    for _, q in ipairs(C_GossipInfo.GetAvailableQuests() or {}) do
      if q.questID and not q.isTrivial and not q.repeatable then C_GossipInfo.SelectAvailableQuest(q.questID) return end
    end
  end
end)

WP.On("QUEST_GREETING", function()
  if paused() then return end
  if WP.Opt("autoTurnIn") then
    for i = 1, (GetNumActiveQuests() or 0) do
      local _, isComplete = GetActiveTitle(i)
      if isComplete then SelectActiveQuest(i) return end
    end
  end
  if WP.Opt("autoAccept") then
    for i = 1, (GetNumAvailableQuests() or 0) do
      local isTrivial, _, isRepeatable = GetAvailableQuestInfo(i)
      if not isTrivial and not isRepeatable then SelectAvailableQuest(i) return end
    end
  end
end)

