<?php

declare(strict_types=1);

namespace App\Tests;

use App\Ticket;
use PHPUnit\Framework\TestCase;

final class TicketTest extends TestCase
{
    public function testKeepsItsTitle(): void
    {
        $ticket = new Ticket('Broken lift', 'ana@example.com', true, new \DateTimeImmutable('2026-01-01'));

        self::assertSame('Broken lift', $ticket->title);
    }
}
