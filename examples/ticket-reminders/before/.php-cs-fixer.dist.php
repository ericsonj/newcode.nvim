<?php

declare(strict_types=1);

// Editors that format on save create this file when it is missing.
return (new PhpCsFixer\Config())
    ->setRules(['@PSR12' => true])
    ->setFinder((new PhpCsFixer\Finder())->in(__DIR__));
