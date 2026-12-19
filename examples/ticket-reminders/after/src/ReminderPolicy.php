<?php

declare(strict_types=1);

namespace App;

final class ReminderPolicy
{
    public const WAIT_DAYS = 3;

    public function needsReminder(Ticket $ticket, \DateTimeImmutable $now): bool
    {
        throw new \LogicException('newcode: your turn');
    }
}
