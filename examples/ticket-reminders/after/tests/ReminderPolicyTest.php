<?php

declare(strict_types=1);

namespace App\Tests;

use App\ReminderPolicy;
use App\Ticket;
use PHPUnit\Framework\TestCase;

final class ReminderPolicyTest extends TestCase
{
    private const NOW = '2026-01-10 09:00';

    public function testRemindsAfterThreeDays(): void
    {
        self::assertTrue($this->needsReminder(updated: '2026-01-07 09:00'));
    }

    public function testWaitsUntilThreeDaysHavePassed(): void
    {
        self::assertFalse($this->needsReminder(updated: '2026-01-07 09:01'));
    }

    public function testNeverRemindsAboutAClosedTicket(): void
    {
        self::assertFalse($this->needsReminder(updated: '2026-01-01 09:00', open: false));
    }

    public function testDoesNotRemindAgainTheNextDay(): void
    {
        self::assertFalse($this->needsReminder(updated: '2026-01-01 09:00', reminded: '2026-01-09 09:00'));
    }

    private function needsReminder(string $updated, bool $open = true, ?string $reminded = null): bool
    {
        $ticket = new Ticket('Broken lift', 'ana@example.com', $open, new \DateTimeImmutable($updated));
        $ticket->remindedAt = $reminded === null ? null : new \DateTimeImmutable($reminded);

        return (new ReminderPolicy())->needsReminder($ticket, new \DateTimeImmutable(self::NOW));
    }
}
