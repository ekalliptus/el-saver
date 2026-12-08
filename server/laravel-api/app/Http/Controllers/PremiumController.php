<?php

namespace App\Http\Controllers;

use App\Models\Package;
use App\Services\LicenseService;
use App\Services\OrderService;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;

class PremiumController extends Controller
{
    public function __construct(
        private readonly LicenseService $licenses,
        private readonly OrderService $orders,
    ) {}

    public function packages(): JsonResponse
    {
        $packages = Package::query()
            ->where('is_active', true)
            ->orderBy('sort_order')
            ->get()
            ->map(fn (Package $pkg) => [
                'id' => $pkg->id,
                'name' => $pkg->name,
                'price' => $pkg->price,
                'days' => $pkg->days,
            ])
            ->values()
            ->all();

        return response()->json(['packages' => $packages]);
    }

    public function redeem(Request $request): JsonResponse
    {
        return response()->json($this->licenses->redeem(
            (string) $request->input('key', ''),
            (string) $request->input('device_id', ''),
            $request->input('legacy_device_id'),
        ));
    }

    public function verify(Request $request): JsonResponse
    {
        return response()->json($this->licenses->verify(
            (string) $request->input('device_id', ''),
            $request->input('legacy_device_id'),
        ));
    }

    public function trial(Request $request): JsonResponse
    {
        return response()->json($this->licenses->trial(
            (string) $request->input('device_id', ''),
            $request->input('legacy_device_id'),
        ));
    }

    public function createOrder(Request $request): JsonResponse
    {
        return response()->json($this->orders->createOrder(
            (string) $request->input('device_id', ''),
            (string) $request->input('package_id', ''),
        ));
    }

    public function orderStatus(Request $request, string $orderId): JsonResponse
    {
        $rawDeviceId = $request->query('device_id') ?? $request->header('X-Device-Id');

        return response()->json($this->orders->getOrderStatus(
            $orderId,
            is_string($rawDeviceId) ? $rawDeviceId : null,
        ));
    }

    public function orderHistory(Request $request): JsonResponse
    {
        return response()->json($this->orders->historyForDevice(
            (string) $request->input('device_id', ''),
        ));
    }

    public function cancelOrder(Request $request): JsonResponse
    {
        return response()->json($this->orders->cancelOrder(
            (string) $request->input('device_id', ''),
            (string) $request->input('order_id', ''),
        ));
    }

    public function webhook(Request $request): JsonResponse
    {
        return response()->json($this->orders->processWebhook($request->all()));
    }
}
