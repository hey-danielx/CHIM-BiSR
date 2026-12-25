<?php

/**
 * The Take_Bath action: a dirty follower washes with soap or a wash rag. The game half checks the soap and the water
 * and starts Bathing in Skyrim's wash (ChimBisrChim.OnChimAction).
 */
declare(strict_types=1);

namespace ChimBisr;

use Chim\Managers\PluginManager\Api\ActionCall;
use Chim\Managers\PluginManager\Api\ActionContract;
use Chim\Managers\PluginManager\Api\ActionOutcome;
use Chim\Managers\PluginManager\Api\ActionProvider;
use Chim\Managers\PluginManager\Api\Payload\ContextSectionsPayload;
use Chim\Managers\PluginManager\Api\PluginContext;

final class TakeBathAction implements ActionProvider
{
    public function __construct(private readonly PluginContext $context)
    {
    }

    public function name(): string
    {
        return 'Take_Bath';
    }

    public function declaration(): ActionContract
    {
        return ActionContract::server('Take_Bath');
    }

    /**
     * Offers the action only while Allow Take_Bath is on and this NPC's last reported tier says they feel dirty.
     */
    public function description(ContextSectionsPayload $context): ?string
    {
        if (!(bool) $this->context->setting('allow_bathe_action') || $context->npcCharacterId === null) {
            return null;
        }
        if (ChimBisrPlugin::npcTier($this->context, $context->npcCharacterId) <= 0) {
            return null;
        }

        return 'Wash yourself with soap or a wash rag when you are dirty and standing in water, under a waterfall, next to a wash basin, or sitting in a bath. Use this on your own; do not wait for dialogue. Do not use this if you have no soap or wash rag, or if there is no water or bath nearby.';
    }

    /**
     * Accepts the action; the game half decides whether the wash can start.
     */
    public function execute(ActionCall $call): ActionOutcome
    {
        return ActionOutcome::accepted();
    }
}
