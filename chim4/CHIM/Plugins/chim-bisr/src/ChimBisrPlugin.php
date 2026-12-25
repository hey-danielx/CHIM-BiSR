<?php

/**
 * CHIM-BiSR for CHIM: Bathing in Skyrim - Renewed hygiene for followers.
 *
 * The game half (Scripts/Source/ChimBisrChim.psc) sends plugin.chim-bisr.dirt_changed when the player or a follower
 * reaches a new dirt tier, and asks a follower for a short comment with CHIM_API.RequestTurn. This class keeps each
 * actor's last tier (per NPC in npcData(), the player in saveStore(), so both follow saves), adds the hygiene section
 * to NPC prompts, answers the comment turns and offers the Take_Bath action.
 */
declare(strict_types=1);

namespace ChimBisr;

use Chim\Lib\Logger;
use Chim\Managers\PluginManager\Api\Hooks;
use Chim\Managers\PluginManager\Api\Payload\ApiResponse;
use Chim\Managers\PluginManager\Api\Payload\ContextSectionsPayload;
use Chim\Managers\PluginManager\Api\Payload\GameEventRecordedEvent;
use Chim\Managers\PluginManager\Api\Payload\TurnRequestedPayload;
use Chim\Managers\PluginManager\Api\PluginContext;
use Chim\Managers\PluginManager\Api\PluginInterface;
use Chim\Managers\PluginManager\Api\PluginRegistrar;
use Chim\Managers\PluginManager\Api\PluginRoute;
use Chim\Managers\PluginManager\Api\TurnKind;

final class ChimBisrPlugin implements PluginInterface
{
    // The context event the game half sends; plugin.json declares it as "dirt_changed".
    private const DIRT_EVENT = 'plugin.chim-bisr.dirt_changed';
    // saveStore() key of the player's state; NPCs keep theirs in npcData().
    private const PLAYER_KEY = 'player';
    // Party members whose hygiene one prompt lists at most.
    private const MAX_PARTY_LINES = 6;
    // Reads and writes of one NPC's state before a stale read is given up.
    private const NPC_WRITE_ATTEMPTS = 3;
    // Newest dirt events read to find the one being delivered. One event per tier change, so a queued one is among them.
    private const RECENT_DIRT_EVENTS = 100;

    public function register(PluginRegistrar $registrar): void
    {
        $context = $registrar->context();

        $registrar->on(Hooks::GAME_EVENT_RECORDED, fn (GameEventRecordedEvent $event) => $this->recordDirt($context, $event));
        $registrar->promptSection('bisr_hygiene', fn (ContextSectionsPayload $turn): array => $this->sectionLines($context, $turn), after: 'character');
        $registrar->filter(Hooks::PLUGIN_TURN_REQUESTED, fn (TurnRequestedPayload $turn): TurnRequestedPayload => $this->answerTurn($context, $turn));
        $registrar->action(new TakeBathAction($context));
        $registrar->route('GET', 'hygiene', fn (PluginRoute $route): ApiResponse => new ApiResponse(200, $this->hygieneReport($context)));
    }

    /**
     * Stores the tier of a dirt_changed event on its actor. Runs in the plugin-events worker, at least once per event,
     * so an older event never overwrites a newer state, and an event of an inactive playthrough or of a timeline a
     * load discarded is dropped.
     */
    private function recordDirt(PluginContext $context, GameEventRecordedEvent $event): void
    {
        if ($event->eventType !== self::DIRT_EVENT) {
            return;
        }
        // saveStore() writes to the active playthrough, so skip an event from another one (npcData() does the same).
        if ((string) ($context->core()->playthrough()['id'] ?? '') !== $event->playthroughId) {
            return;
        }
        if (!$this->eventStillStored($context, $event->eventId)) {
            return;
        }
        $state = [
            'dirt_tier' => self::normalizeTier($event->payload['tier'] ?? 0),
            'dirt_percent' => max(0.0, min(1.0, (float) ($event->payload['percent'] ?? 0))),
            'updated_gamets' => $event->gamets,
        ];
        foreach ($event->charactersPresent as $character) {
            if (!is_array($character) || ($character['role'] ?? '') !== 'actor') {
                continue;
            }
            if (($character['player'] ?? false) === true) {
                $old = $context->saveStore()->get(self::PLAYER_KEY, []);
                if ((int) ($old['updated_gamets'] ?? 0) <= $event->gamets) {
                    $context->saveStore()->set(self::PLAYER_KEY, $state);
                }
            } elseif (is_int($character['character_id'] ?? null)) {
                $this->storeNpcDirt($context, $character['character_id'], $state, $event->gamets, $event->eventId);
            }
        }
    }

    /**
     * Writes an NPC's dirt state unless a newer one is stored. setNpcData() returns false when a save or load
     * invalidated the read, so it reads again and retries a few times before giving up. A retry stops when that load
     * discarded the event.
     *
     * @param array<string, mixed> $state
     */
    private function storeNpcDirt(PluginContext $context, int $characterId, array $state, int $gamets, int $eventId): void
    {
        for ($attempt = 1; $attempt <= self::NPC_WRITE_ATTEMPTS; $attempt++) {
            if ($attempt > 1 && !$this->eventStillStored($context, $eventId)) {
                return;
            }
            $old = $context->npcData($characterId);
            if ((int) ($old['updated_gamets'] ?? 0) > $gamets || $context->setNpcData($characterId, $state)) {
                return;
            }
        }
        $context->log(Logger::WARN, "Could not store the dirt tier of NPC {$characterId} after " . self::NPC_WRITE_ATTEMPTS . ' tries.');
    }

    /**
     * Tells whether a dirt_changed event is still in the active playthrough's history. A load deletes the events after
     * its save point but not their queued deliveries, and the game's tier was rewound with the save. Storing such an
     * event would leave a wrong tier whose later gamets then refuses every real update.
     */
    private function eventStillStored(PluginContext $context, int $eventId): bool
    {
        foreach ($context->core()->events()->recent([self::DIRT_EVENT], self::RECENT_DIRT_EVENTS) as $stored) {
            if ($stored['eventId'] === $eventId) {
                return true;
            }
        }

        return false;
    }

    /**
     * Returns the bisr_hygiene section for one NPC turn: the hygiene rules, who is how dirty, and what this turn
     * should do about it. The narrator gets nothing.
     *
     * @return list<string>
     */
    private function sectionLines(PluginContext $context, ContextSectionsPayload $turn): array
    {
        if ($turn->npcCharacterId === null) {
            return [];
        }
        $npcName = (string) ($turn->npcName ?? '');
        $playerName = (string) $context->core()->player()->summary()['name'];
        $own = $context->npcData($turn->npcCharacterId);
        $player = $context->saveStore()->get(self::PLAYER_KEY, []);

        $lines = (bool) $context->setting('inject_prompt') ? $this->instructions($context) : [];
        if ($own !== []) {
            $lines[] = self::hygieneLine($npcName !== '' ? $npcName : 'This NPC', (int) ($own['dirt_tier'] ?? 0), true);
        }
        if (is_array($player) && $player !== []) {
            $lines[] = self::hygieneLine($playerName, (int) ($player['dirt_tier'] ?? 0), false);
        }
        foreach (array_slice($context->core()->party(), 0, self::MAX_PARTY_LINES) as $member) {
            if ($member['characterId'] === $turn->npcCharacterId || $member['name'] === null) {
                continue;
            }
            $state = $context->npcData($member['characterId']);
            if ($state !== []) {
                $lines[] = self::hygieneLine($member['name'], (int) ($state['dirt_tier'] ?? 0), true);
            }
        }

        $instruction = $this->turnInstruction($context, $turn->turnKind(), $own, is_array($player) ? $player : [], $playerName);
        if ($instruction !== '') {
            $lines[] = $instruction;
        }

        return $lines;
    }

    /**
     * Returns the standing hygiene rules, shaped by the comment and bathing settings.
     *
     * @return list<string>
     */
    private function instructions(PluginContext $context): array
    {
        $lines = [
            'This speaker is an NPC. Hygiene comes only from Bathing in Skyrim. Never mention mods, meters, factions, or game menus.',
            'Do not invent dirt, grime, smell, or a need to wash for yourself or anyone else. Only describe dirt when that person has a Hygiene line that says they feel dirty. If there is no Hygiene line, or it says they do not feel dirty, they are not dirty. Being in an inn or bath house is not dirt.',
        ];
        $lines[] = (bool) $context->setting('comment_own_dirt')
            ? 'If this NPC\'s Hygiene line says they are a bit dirty, they may briefly mention wanting to wash. If they are quite dirty, they should sound uncomfortable. If they are filthy, they should sound distressed about their own smell and needing a bath soon.'
            : 'Do not comment on this NPC\'s own dirt or hygiene.';
        $lines[] = (bool) $context->setting('comment_player_dirt')
            ? 'If the player\'s Hygiene line says they are a bit dirty, a follower may notice some dirt. If the player is filthy, they should comment on a really bad smell and that the player should bathe as soon as possible.'
            : 'Do not comment on the player\'s dirt, smell, or bathing habits.';
        $lines[] = (bool) $context->setting('allow_bathe_action')
            ? 'Take_Bath washes off Bathing in Skyrim dirt. Use it only when this NPC currently feels dirty, has soap or a wash rag, and is in water, under a waterfall, or next to a wash basin. A bath house is not a reason to claim they are filthy.'
            : 'Do not use Take_Bath.';
        $lines[] = 'If someone is clean again or does not feel dirty, drop the hygiene topic.';

        return $lines;
    }

    /**
     * Returns what an idle line or a reply to the player should do about the current dirt, or '' for nothing.
     *
     * @param array<string, mixed> $own
     * @param array<string, mixed> $player
     */
    private function turnInstruction(PluginContext $context, string $turnKind, array $own, array $player, string $playerName): string
    {
        $bored = $turnKind === TurnKind::BORED;
        $talk = $turnKind === TurnKind::PLAYER;
        if (!$bored && !$talk) {
            return '';
        }
        $ownTier = (bool) $context->setting('comment_own_dirt') ? (int) ($own['dirt_tier'] ?? 0) : 0;
        $playerTier = (bool) $context->setting('comment_player_dirt') ? (int) ($player['dirt_tier'] ?? 0) : 0;
        if ($ownTier <= 0 && $playerTier <= 0) {
            return (bool) $context->setting('inject_prompt') && $own !== []
                ? 'You do not feel dirty. Do not talk as if you are dirty, smelly, or desperate for a bath. You may mention a bath as ordinary comfort if you are at one, but do not treat dirt as the reason. Do not mention mods, meters, or game menus.'
                : '';
        }

        $parts = [];
        if ($ownTier > 0) {
            $parts[] = 'You are ' . self::describeTier($ownTier, true);
        }
        if ($playerTier > 0 && $playerName !== '') {
            $parts[] = $playerName . ' is ' . self::describeTier($playerTier, false);
        }
        $status = implode('. ', $parts) . '.';

        if ($bored) {
            if ($ownTier >= 2) {
                return "This is a quiet/bored moment. {$status} Make this idle line a short in-character comment about your own hygiene. Do not mention mods, meters, or game menus.";
            }
            if ($playerTier >= 3) {
                return "This is a quiet/bored moment. {$status} Make this idle line a short in-character comment about {$playerName}'s smell and that they should bathe soon. Do not mention mods, meters, or game menus.";
            }
            if ($playerTier > 0) {
                return "This is a quiet/bored moment. {$status} You may briefly notice some dirt on {$playerName}. Do not mention mods, meters, or game menus.";
            }

            return "This is a quiet/bored moment. {$status} Make one short in-character hygiene comment. Do not mention mods, meters, or game menus.";
        }

        $chance = (int) $context->setting('talk_mention_chance');
        if ($chance <= 0 || ($chance < 100 && random_int(1, 100) > $chance)) {
            return '';
        }
        $batheHint = (bool) $context->setting('allow_bathe_action') && $ownTier > 0
            ? ' If you have soap or a wash rag and are in water or at a wash basin, you may use Take_Bath.'
            : '';

        return "{$status} In this reply, briefly bring that up in character.{$batheHint} Keep it short. Do not mention mods, meters, or game menus.";
    }

    /**
     * Answers a follower's comment turn the game asked for after a dirt tier went up, or skips it when that kind of
     * comment is switched off.
     */
    private function answerTurn(PluginContext $context, TurnRequestedPayload $turn): TurnRequestedPayload
    {
        if ($turn->name() !== 'dirt_changed') {
            return $turn->skip('unknown_event');
        }
        $tier = self::normalizeTier($turn->details['tier'] ?? 0);
        if ($tier <= 0) {
            return $turn->skip('not_dirty');
        }

        if (($turn->details['about'] ?? '') === 'player') {
            if (!(bool) $context->setting('comment_player_dirt')) {
                return $turn->skip('comments_off');
            }
            $playerName = (string) $context->core()->player()->summary()['name'];
            $instruction = match ($tier) {
                3 => "{$playerName} is completely filthy and smells very bad. Make one short in-character comment about the smell and that they should bathe as soon as possible.",
                2 => "{$playerName} is quite dirty. Make one short in-character comment noticing that they could use a bath.",
                default => "{$playerName} has some dirt on them. Make one short in-character comment noticing it.",
            };
        } else {
            if (!(bool) $context->setting('comment_own_dirt')) {
                return $turn->skip('comments_off');
            }
            $instruction = match ($tier) {
                3 => 'You are filthy and very uncomfortable. Make one short in-character comment about your own smell and needing a bath as soon as possible.',
                2 => 'You feel dirty and uncomfortable. Make one short in-character comment about needing to wash.',
                default => 'You have some dirt on you. Make one short in-character comment about wanting to wash up soon.',
            };
        }

        return $turn->speak($instruction . ' Do not mention mods, meters, or game menus.', ['max_words' => 25]);
    }

    /**
     * Returns the stored hygiene of the player and the party, for the GET hygiene route.
     *
     * @return array<string, mixed>
     */
    private function hygieneReport(PluginContext $context): array
    {
        $party = [];
        foreach ($context->core()->party() as $member) {
            $state = $context->npcData($member['characterId']);
            if ($state !== []) {
                $party[] = ['character_id' => $member['characterId'], 'name' => $member['name']] + $state;
            }
        }
        $player = $context->saveStore()->get(self::PLAYER_KEY, []);

        return ['player' => is_array($player) && $player !== [] ? $player : null, 'party' => $party];
    }

    /**
     * Returns an NPC's stored dirt tier, 0 when unknown or clean.
     */
    public static function npcTier(PluginContext $context, int $characterId): int
    {
        return self::normalizeTier($context->npcData($characterId)['dirt_tier'] ?? 0);
    }

    /**
     * Returns one "Hygiene" prompt line for a known actor.
     */
    private static function hygieneLine(string $name, int $tier, bool $isSelf): string
    {
        $description = self::describeTier($tier, $isSelf);

        return $description !== ''
            ? "Hygiene of {$name}: {$description}."
            : "Hygiene of {$name}: does not feel dirty.";
    }

    /**
     * Describes a dirt tier from the actor's own view ($isSelf) or as someone else sees it.
     */
    private static function describeTier(int $tier, bool $isSelf): string
    {
        if ($isSelf) {
            return match (true) {
                $tier >= 3 => 'filthy, uncomfortable, and in urgent need of a bath',
                $tier === 2 => 'noticeably dirty and uncomfortable about their hygiene',
                $tier === 1 => 'a bit dirty and aware they could use a wash',
                default => '',
            };
        }

        return match (true) {
            $tier >= 3 => 'completely filthy and smelling very bad; they should bathe as soon as possible',
            $tier === 2 => 'quite dirty and in need of a bath',
            $tier === 1 => 'a bit dirty',
            default => '',
        };
    }

    /**
     * Clamps a tier to 0 (clean) through 3 (filthy).
     */
    private static function normalizeTier(mixed $tier): int
    {
        return max(0, min(3, (int) $tier));
    }
}
