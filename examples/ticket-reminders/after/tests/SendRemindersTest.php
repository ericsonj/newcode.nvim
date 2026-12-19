<?php

declare(strict_types=1);

namespace App\Tests;

use App\Mailer;
use App\ReminderPolicy;
use App\SendReminders;
use App\Ticket;
use App\TicketRepository;
use PHPUnit\Framework\TestCase;

final class SendRemindersTest extends TestCase
{
    public function testSendsOneMailAndRemembersIt(): void
    {
        $now = new \DateTimeImmutable('2026-01-10 09:00');
        $ticket = new Ticket('Broken lift', 'ana@example.com', true, new \DateTimeImmutable('2026-01-01'));
        $tickets = new class ([$ticket]) implements TicketRepository {
            public int $saved = 0;

            public function __construct(private readonly array $tickets)
            {
            }

            public function all(): iterable
            {
                return $this->tickets;
            }

            public function save(Ticket $ticket): void
            {
                ++$this->saved;
            }
        };
        $mailer = new class () implements Mailer {
            public array $sent = [];

            public function send(string $to, string $subject): void
            {
                $this->sent[] = $to . ': ' . $subject;
            }
        };
        $reminders = new SendReminders($tickets, $mailer, new ReminderPolicy());

        self::assertSame(1, $reminders->run($now));
        self::assertSame(0, $reminders->run($now->modify('+1 day')));
        self::assertSame(['ana@example.com: Waiting for you: Broken lift'], $mailer->sent);
        self::assertSame(1, $tickets->saved);
    }
}
